# One-time setup: register the two Windows Scheduled Tasks this bot needs.
#
#   <name>          - starts run-bot.ps1 at logon (the supervisor)
#   <name>Watchdog  - runs watchdog-bot.ps1 every 2 minutes
#
# Run this from a normal PowerShell prompt in the bot directory:
#     powershell -ExecutionPolicy Bypass -File .\register-tasks.ps1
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

# -WindowStyle Hidden keeps a console from flashing up at every logon.
$action = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$RunPs1`""
$trigger = New-ScheduledTaskTrigger -AtLogOn
# StartWhenAvailable so a machine that was asleep at the trigger time still
# starts the bot when it wakes, instead of silently skipping the run.
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit ([TimeSpan]::Zero)

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
    -Settings $settings -Force | Out-Null
Write-Host "Registered scheduled task '$TaskName' (starts at logon)."

# The watchdog runs on a repeating schedule. Register-ScheduledTask can hit
# "Access denied" for sub-daily repetition on a non-elevated session on some
# systems; schtasks.exe with /SC MINUTE works there, so use it directly.
& schtasks /Create /TN $WdName /F /SC MINUTE /MO 2 `
    /TR "powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$WdPs1`"" | Out-Null
if ($LASTEXITCODE -ne 0) { throw "Failed to register watchdog task '$WdName'." }
Write-Host "Registered scheduled task '$WdName' (runs every 2 minutes)."

Write-Host ''
Write-Host 'Start it now with:'
Write-Host "    Start-ScheduledTask -TaskName $TaskName"
Write-Host 'Then check logs\bot.out.log for the "online as" line.'
