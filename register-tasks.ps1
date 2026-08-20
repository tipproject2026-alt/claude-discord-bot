# One-time setup: register the two Windows Scheduled Tasks this bot needs.
#
#   <name>          - starts run-bot.ps1 at logon (the supervisor)
#   <name>Watchdog  - runs watchdog-bot.ps1 every 2 minutes
#
# RUN THIS AS ADMINISTRATOR. Windows refuses to create a logon-triggered task
# from a normal prompt: `schtasks /SC ONLOGON`, `schtasks /XML` and
# `Register-ScheduledTask -AtLogOn` all fail with a bare "Access is denied"
# (verified). Only the every-N-minutes form works unelevated, so the watchdog
# alone could be registered without this - the supervisor cannot.
#
#     Right-click PowerShell -> Run as administrator, then:
#     powershell -ExecutionPolicy Bypass -File .\register-tasks.ps1
#
# The tasks themselves run at your NORMAL privilege level; elevation is needed
# only to create them.
#
# NOTE: keep this file pure ASCII (see the same note in run-bot.ps1).
$ErrorActionPreference = 'Stop'

$BotDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$TaskName = if ($env:BOT_TASK_NAME) { $env:BOT_TASK_NAME } else { 'ClaudeDiscordBot' }
$WdName   = "${TaskName}Watchdog"
$RunPs1   = Join-Path $BotDir 'run-bot.ps1'
$WdPs1    = Join-Path $BotDir 'watchdog-bot.ps1'

foreach ($f in @($RunPs1, $WdPs1)) {
    if (-not (Test-Path $f)) { throw "Missing $f" }
}
if (-not (Test-Path (Join-Path $BotDir 'bot.env'))) {
    throw 'Missing bot.env - copy bot.env.example to bot.env and fill it in first.'
}

$isAdmin = ([Security.Principal.WindowsPrincipal] `
            [Security.Principal.WindowsIdentity]::GetCurrent()
           ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    throw ('This must run in an ELEVATED PowerShell (Run as administrator). ' +
           'Windows will not create a logon-triggered task otherwise.')
}

# schtasks.exe is used rather than Register-ScheduledTask because the cmdlet is
# denied more often, and because schtasks is present on every Windows build.
#
# The inner quotes are escaped as \" on purpose: PowerShell strips plain quotes
# when handing arguments to a native executable, which produces
# `-File C:\Users\Jane Smith\bot\run-bot.ps1` and breaks any path with a space.
function New-TaskCommand($script) {
    return 'powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File \"' + $script + '\"'
}

& schtasks /Create /TN $TaskName /F /SC ONLOGON /TR (New-TaskCommand $RunPs1) | Out-Null
if ($LASTEXITCODE -ne 0) { throw "Failed to register '$TaskName' (exit $LASTEXITCODE)." }

# schtasks gives every task a 72-hour execution limit, which would kill the
# supervisor after three days of uptime - the exact thing it exists to prevent.
# There is no schtasks flag for this, so fix it through the cmdlet afterwards.
try {
    Set-ScheduledTask -TaskName $TaskName -Settings (
        New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries `
            -DontStopIfGoingOnBatteries -StartWhenAvailable `
            -ExecutionTimeLimit ([TimeSpan]::Zero)) | Out-Null
    Write-Host "Registered '$TaskName' (starts at logon, no run-time limit)."
} catch {
    Write-Warning ("Registered '$TaskName', but could not clear its 72-hour " +
        "execution limit: $($_.Exception.Message)")
    Write-Warning ("Fix it by hand in Task Scheduler: task properties -> Settings " +
        "-> untick 'Stop the task if it runs longer than'.")
}

& schtasks /Create /TN $WdName /F /SC MINUTE /MO 2 /TR (New-TaskCommand $WdPs1) | Out-Null
if ($LASTEXITCODE -ne 0) { throw "Failed to register '$WdName' (exit $LASTEXITCODE)." }
Write-Host "Registered '$WdName' (runs every 2 minutes)."

Write-Host ''
Write-Host 'Start it now with:'
Write-Host "    Start-ScheduledTask -TaskName $TaskName"
Write-Host 'Then check logs\bot.out.log for the "online as" line.'
