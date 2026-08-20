# Bot launcher / supervisor for Windows.
#
# Task Scheduler starts this at logon; the loop at the bottom is the keep-alive
# half, relaunching the daemon if it ever exits.
#
# NOTE: keep this file pure ASCII. Windows PowerShell 5.1 reads .ps1 as the ANSI
# codepage unless the file has a UTF-8 BOM, so non-ASCII characters here turn
# into mojibake and the script fails to parse. Put non-ASCII text in
# config/persona.md instead, which is read as UTF-8 by Python.
$ErrorActionPreference = 'Stop'

# Everything is derived from this script's own location, so the checkout can
# live anywhere without editing paths.
$BotDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$Script  = Join-Path $BotDir 'bot.py'
$EnvFile = Join-Path $BotDir 'bot.env'
$LogDir  = Join-Path $BotDir 'logs'
$OutLog  = Join-Path $LogDir 'bot.out.log'
$ErrLog  = Join-Path $LogDir 'bot.err.log'

if (-not (Test-Path $EnvFile)) {
    throw "Missing $EnvFile - copy bot.env.example to bot.env and fill it in."
}
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

# Prefer an explicit BOT_PYTHON, else whatever `python` resolves to on PATH.
$Python = $env:BOT_PYTHON
if (-not $Python) {
    $cmd = Get-Command python -ErrorAction SilentlyContinue
    if (-not $cmd) { throw 'python not found on PATH; set BOT_PYTHON to its full path.' }
    $Python = $cmd.Source
}

# Load bot.env (KEY=VALUE lines, '#' comments) into the process environment.
foreach ($line in Get-Content $EnvFile -Encoding UTF8) {
    $t = $line.Trim()
    if (-not $t -or $t.StartsWith('#')) { continue }
    $i = $t.IndexOf('=')
    if ($i -lt 1) { continue }
    Set-Item -Path ('Env:' + $t.Substring(0, $i).Trim()) -Value $t.Substring($i + 1).Trim()
}

# claude.exe usually lives in ~\.local\bin, which a Scheduled Task's PATH may not
# include.
$env:PATH = "$env:USERPROFILE\.local\bin;$env:PATH"

$WorkDir = $env:BOT_WORKDIR
if (-not $WorkDir) { $WorkDir = $env:USERPROFILE }

# Redirection is delegated to cmd.exe because it must APPEND (>>) across
# restarts and keep stdout and stderr in separate files. PowerShell's
# Start-Process -RedirectStandardOutput truncates instead of appending.
$redirect = '/c ""{0}" "{1}" >> "{2}" 2>> "{3}""' -f $Python, $Script, $OutLog, $ErrLog

# These files are appended to forever. Left alone, the error log fills up with
# gateway reconnect churn (a laptop that sleeps produces a lot of it) and can
# eventually fill the disk. Rotating one generation is enough to answer "what
# happened recently". Checked at the top of each iteration, which is exactly
# when no cmd.exe child holds a handle on them.
$LogMaxBytes = 10MB
function Rotate-IfBig($path) {
    try {
        if ((Test-Path $path) -and ((Get-Item $path).Length -gt $LogMaxBytes)) {
            Move-Item -Path $path -Destination "$path.1" -Force -ErrorAction SilentlyContinue
        }
    } catch {}
}

# Keep-alive: relaunch if the daemon exits for any reason. The delay stops a
# crash-on-boot (bad token, revoked auth) from spinning the CPU.
while ($true) {
    Rotate-IfBig $OutLog
    Rotate-IfBig $ErrLog
    $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    Add-Content -Path $OutLog -Value "[$stamp] starting bot.py" -Encoding UTF8
    $p = Start-Process -FilePath 'cmd.exe' -ArgumentList $redirect `
                       -WorkingDirectory $WorkDir `
                       -WindowStyle Hidden -PassThru -Wait
    $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    Add-Content -Path $ErrLog -Value "[$stamp] exited (code $($p.ExitCode)) - restarting in 5s" -Encoding UTF8
    Start-Sleep -Seconds 5
}
