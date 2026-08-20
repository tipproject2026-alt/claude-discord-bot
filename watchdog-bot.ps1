# Watchdog for the Discord bot daemon. Register it as its own Scheduled Task
# running every couple of minutes (see register-tasks.ps1).
#
# It does two jobs:
#   1. Recovery - if the heartbeat file goes stale the daemon is hung or dead,
#      so kill the process tree and let Task Scheduler start a clean one.
#   2. Graceful restart - apply a restart requested from Discord (`/restart`)
#      once every channel is idle, so a code update never aborts work in flight.
#
# Why this cannot live inside the bot: every turn runs as
# powershell.exe(daemon) -> python.exe -> claude.exe, so a restart triggered
# from inside a turn would be killing its own ancestor, and would also abort
# whatever other channels were mid-turn. This script runs from its own
# Task Scheduler root, outside that tree, which is what makes the kill safe.
#
# NOTE: keep this file pure ASCII (see the same note in run-bot.ps1).
$ErrorActionPreference = 'Stop'

$BotDir      = Split-Path -Parent $MyInvocation.MyCommand.Path
$EnvFile     = Join-Path $BotDir 'bot.env'
$Heartbeat   = Join-Path $BotDir 'state\heartbeat.txt'
$StateFile   = Join-Path $BotDir 'state\watchdog.json'
$ActiveTurns = Join-Path $BotDir 'state\active_turns.json'
$RestartReq  = Join-Path $BotDir 'state\restart_requested.json'
$Log         = Join-Path $BotDir 'logs\watchdog.log'
$TaskName    = if ($env:BOT_TASK_NAME) { $env:BOT_TASK_NAME } else { 'ClaudeDiscordBot' }

# Heartbeat older than this = hung. The bot writes it every 30s by default, so
# 180s tolerates a few missed writes without being trigger-happy.
$StaleSec   = if ($env:BOT_WD_STALE_SEC)   { [int]$env:BOT_WD_STALE_SEC }   else { 180 }
# Flap protection: if we restart this many times inside the window, something is
# broken in a way restarting will not fix (bad token, revoked auth). Stop and
# shout instead of looping forever.
$FlapWindow = if ($env:BOT_WD_FLAP_WINDOW) { [int]$env:BOT_WD_FLAP_WINDOW } else { 900 }
$FlapMax    = if ($env:BOT_WD_FLAP_MAX)    { [int]$env:BOT_WD_FLAP_MAX }    else { 4 }
# A graceful restart waits for idle, but not forever - otherwise one permanently
# busy room could postpone a code update indefinitely.
$GracefulMaxWaitSec = 1200

function Write-WLog($msg) {
    $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    New-Item -ItemType Directory -Force -Path (Split-Path $Log) | Out-Null
    try {
        if ((Test-Path $Log) -and ((Get-Item $Log).Length -gt 5MB)) {
            Move-Item $Log "$Log.1" -Force -ErrorAction SilentlyContinue
        }
    } catch {}
    Add-Content -Path $Log -Value "[$stamp] $msg" -Encoding UTF8
}

function Load-Env {
    $map = @{}
    if (-not (Test-Path $EnvFile)) { return $map }
    foreach ($line in Get-Content $EnvFile -Encoding UTF8) {
        $t = $line.Trim()
        if (-not $t -or $t.StartsWith('#')) { continue }
        $i = $t.IndexOf('=')
        if ($i -lt 1) { continue }
        $map[$t.Substring(0, $i).Trim()] = $t.Substring($i + 1).Trim()
    }
    return $map
}

function Send-Alert($envmap, $text) {
    # Posted straight to the Discord REST API rather than through the bot,
    # because the situations worth alerting about are exactly the ones where the
    # bot is not running.
    $token = $envmap['BOT_DISCORD_TOKEN']
    $chan  = $envmap['BOT_COMMAND_CHANNEL_ID']
    if (-not $token -or -not $chan) { return }
    try {
        # The User-Agent header is REQUIRED: Discord's edge returns 403 for a
        # request that sends none, even with a valid bot token.
        Invoke-RestMethod -Method Post `
            -Uri "https://discord.com/api/v10/channels/$chan/messages" `
            -Headers @{ Authorization = "Bot $token"; 'User-Agent' = 'bot-watchdog/1.0' } `
            -ContentType 'application/json; charset=utf-8' `
            -Body ([System.Text.Encoding]::UTF8.GetBytes((@{ content = $text } | ConvertTo-Json))) | Out-Null
    } catch {
        Write-WLog "alert failed: $($_.Exception.Message)"
    }
}

# Match on THIS install's absolute paths, never on a bare file name.
# A bare '*bot.py*' also matches, say, C:\other\my_bot.py, so a second bot on
# the same machine - or an unrelated script - gets force-killed by this
# watchdog. Verified: the pattern '*bot.py*' matches a process running
# '...\some_bot.py'. Substring matching on script names is not safe here.
$RunScript = Join-Path $BotDir 'run-bot.ps1'
$BotScript = Join-Path $BotDir 'bot.py'

function Restart-Bot {
    # Kill this install's supervisor (taking its hung cmd/python children with
    # it) plus any orphaned python, then let Task Scheduler start a clean one.
    #
    # The supervisor match requires the '-File <path>' launch form rather than
    # the path merely appearing somewhere on the command line. Matching on
    # Name -eq 'powershell.exe' alone is NOT safe: any PowerShell whose
    # arguments mention the script would match, including an operator's own
    # shell running a one-liner about it, which would then die mid-command.
    foreach ($p in (Get-CimInstance Win32_Process | Where-Object {
                $_.Name -eq 'powershell.exe' -and
                $_.CommandLine -like "*-File*$RunScript*" })) {
        Write-WLog "killing supervisor PID $($p.ProcessId)"
        & taskkill /PID $p.ProcessId /T /F 2>$null | Out-Null
    }
    foreach ($p in (Get-CimInstance Win32_Process | Where-Object {
                $_.Name -eq 'python.exe' -and $_.CommandLine -like "*$BotScript*" })) {
        Write-WLog "killing orphan python PID $($p.ProcessId)"
        & taskkill /PID $p.ProcessId /F 2>$null | Out-Null
    }
    Start-Sleep -Seconds 2
    try { Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue } catch {}
    Start-Sleep -Seconds 2
    Start-ScheduledTask -TaskName $TaskName
    Write-WLog "restarted scheduled task $TaskName"
}

try {
    $envmap = Load-Env
    $now = [long]([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())

    # Heartbeat freshness is the single source of truth: if something wrote it
    # within StaleSec, the asyncio event loop is alive. Checking for a running
    # python.exe is NOT equivalent - the known bad state is a process that still
    # exists while its event loop is wedged.
    $hbAge = $null
    if (Test-Path $Heartbeat) {
        try { $hbAge = $now - [long]((Get-Content $Heartbeat -Raw).Trim()) } catch { $hbAge = $null }
    }
    $healthy = ($null -ne $hbAge) -and ($hbAge -le $StaleSec)

    $st = $null
    if (Test-Path $StateFile) { try { $st = Get-Content $StateFile -Raw | ConvertFrom-Json } catch {} }
    $restarts = @()
    if ($st -and $st.restarts) {
        $restarts = @($st.restarts | Where-Object { ($now - [long]$_) -lt $FlapWindow })
    }
    $outage = [bool]($st -and $st.outage)

    # --- graceful restart requested from Discord ----------------------------
    if ($healthy -and (Test-Path $RestartReq)) {
        $req = $null
        # -Encoding UTF8 matters: the reason string comes from a chat message and
        # may be non-ASCII. Read with the PS 5.1 default it becomes control
        # characters, which Discord then rejects with HTTP 400.
        try { $req = Get-Content $RestartReq -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
        $activeCount = 0
        if (Test-Path $ActiveTurns) {
            try {
                $at = Get-Content $ActiveTurns -Raw | ConvertFrom-Json
                $activeCount = @($at.PSObject.Properties).Count
            } catch {}
        }
        $waited = if ($req -and $req.requested_at) { $now - [long]$req.requested_at } else { 0 }
        if ($activeCount -eq 0 -or $waited -ge $GracefulMaxWaitSec) {
            $why = if ($activeCount -eq 0) { 'all channels idle' } else { "waited ${waited}s" }
            Write-WLog "applying graceful restart ($why)"
            Restart-Bot
            Remove-Item $RestartReq -Force -ErrorAction SilentlyContinue
            Send-Alert $envmap "Restarted on request ($why)."
        } else {
            Write-WLog "graceful restart pending: $activeCount channel(s) busy, waited ${waited}s"
        }
        # Return either way: a healthy bot needs no recovery check this run.
        return
    }

    # --- recovery ------------------------------------------------------------
    if ($healthy) {
        if ($outage) {
            Write-WLog "recovered (heartbeat age ${hbAge}s)"
            Send-Alert $envmap "Bot is back up."
        }
        $st = @{ restarts = $restarts; outage = $false }
        $st | ConvertTo-Json | Set-Content $StateFile -Encoding UTF8
        return
    }

    $ageText = if ($null -eq $hbAge) { 'no heartbeat file' } else { "heartbeat ${hbAge}s old" }
    Write-WLog "UNHEALTHY: $ageText"

    if ($restarts.Count -ge $FlapMax) {
        Write-WLog "flap limit hit ($($restarts.Count) restarts in ${FlapWindow}s) - not restarting"
        if (-not $outage) {
            Send-Alert $envmap ("Bot is down and restarting it is not helping " +
                "($($restarts.Count) attempts in $([int]($FlapWindow / 60)) min). " +
                "Needs a human - check logs/bot.err.log.")
        }
        $st = @{ restarts = $restarts; outage = $true }
        $st | ConvertTo-Json | Set-Content $StateFile -Encoding UTF8
        return
    }

    Restart-Bot
    $restarts += $now
    $st = @{ restarts = $restarts; outage = $true }
    $st | ConvertTo-Json | Set-Content $StateFile -Encoding UTF8
    Send-Alert $envmap "Bot was unresponsive ($ageText) - restarted it."
} catch {
    Write-WLog "watchdog error: $($_.Exception.Message)"
}
