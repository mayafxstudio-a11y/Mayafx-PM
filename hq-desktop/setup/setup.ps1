# Mayafx HQ - DESKTOP setup (no AI): Docker Desktop + n8n + Telegram briefs and reminders.
# ASCII only (Windows PowerShell 5.1). Safe to run again: it keeps your answers in ..\.env
$ErrorActionPreference = "Continue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ROOT = Split-Path $PSScriptRoot -Parent
$ENVF = Join-Path $ROOT ".env"
$BAT  = Join-Path $ROOT "SETUP.bat"
$Host.UI.RawUI.WindowTitle = "Mayafx HQ - Desktop setup"
Set-Location $ROOT

function Say($t, $c = "Cyan") { Write-Host ""; Write-Host $t -ForegroundColor $c }
function Ok($t)   { Write-Host "  OK  $t" -ForegroundColor Green }
function Warn($t) { Write-Host "  !!  $t" -ForegroundColor Yellow }
function Stop-Setup($t) { Write-Host ""; Write-Host $t -ForegroundColor Red; Read-Host "Press Enter to close"; exit 1 }
function Ask($q, $def = "") {
    $s = if ($def) { " [$def]" } else { "" }
    $a = Read-Host "  $q$s"
    if ([string]::IsNullOrWhiteSpace($a)) { return $def } else { return $a.Trim() }
}
function YesNo($q) { (Ask "$q (y/n)" "y") -match '^[yY]' }
function Resume-AfterRestart {
    # run this setup again automatically after the next sign-in
    New-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce" -Name "MayafxHQSetup" -Value "`"$BAT`"" -PropertyType String -Force | Out-Null
}
function Restart-Now($why) {
    Resume-AfterRestart
    Say "$why`n  The PC must restart. This setup opens again by itself after you sign in." "Yellow"
    if (YesNo "Restart now?") { Restart-Computer -Force }
    Read-Host "Restart the PC when you are ready. Press Enter to close"; exit 0
}

Say "MAYAFX HQ - DESKTOP SETUP" "Magenta"
Write-Host "  This PC will send your HQ briefs (9 AM, 2 PM, 8 PM) and to-do reminders to Telegram."
Write-Host "  No AI is needed. It reads your Google Sheet, the same one HQ uses."

# ---------------------------------------------------------------- 1. requirements
Say "[1/6] Requirements"
if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    Stop-Setup "winget (App Installer) is missing. Install 'App Installer' from the Microsoft Store, then run SETUP.bat again."
}
Ok "winget"

# WSL 2 (Docker Desktop runs on it)
$wslFlag = Join-Path $ROOT ".wsl-installed"
wsl.exe --status *> $null
if ($LASTEXITCODE -ne 0 -and -not (Test-Path $wslFlag)) {
    Warn "Windows Subsystem for Linux (needed by Docker) is not installed. Installing..."
    wsl.exe --install --no-distribution
    Set-Content $wslFlag "installed"
    Restart-Now "WSL was installed."
}
Ok "WSL"

$dockerExe = Join-Path $env:ProgramFiles "Docker\Docker\Docker Desktop.exe"
if (-not (Get-Command docker -ErrorAction SilentlyContinue) -and -not (Test-Path $dockerExe)) {
    Warn "Docker Desktop is not installed. Installing (about 600 MB, a few minutes)..."
    winget install -e --id Docker.DockerDesktop --accept-package-agreements --accept-source-agreements
    if (-not (Test-Path $dockerExe)) { Stop-Setup "Docker Desktop did not install. Install it from docker.com, then run SETUP.bat again." }
    Restart-Now "Docker Desktop was installed."
}
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { $env:Path += ";" + (Join-Path $env:ProgramFiles "Docker\Docker\resources\bin") }

function Test-DockerEngine { docker info *> $null; return ($LASTEXITCODE -eq 0) }
if (-not (Test-DockerEngine)) {
    if (Test-Path $dockerExe) { Start-Process $dockerExe }
    Write-Host "  Starting Docker Desktop. If it shows a terms window, click Accept (no need to sign in)."
    Write-Host "  Waiting" -NoNewline
    for ($i = 0; $i -lt 72 -and -not (Test-DockerEngine); $i++) { Start-Sleep 5; Write-Host "." -NoNewline }
    Write-Host ""
    if (-not (Test-DockerEngine)) { Stop-Setup "Docker did not start. Open Docker Desktop, wait until it says 'Engine running', then run SETUP.bat again." }
}
Ok "Docker is running"

# The old AI setup (AI server, Ollama, old n8n) is not needed any more and would send double messages.
$old = @(docker ps -a --format "{{.Names}}" 2>$null) | Where-Object { $_ -in @("mayafx-hq-ai", "mayafx-ollama", "mayafx-n8n", "mayafx-tunnel") }
if ($old) {
    Warn ("Found the old AI setup: " + ($old -join ", "))
    if (YesNo "Stop it? (recommended - it would send double Telegram messages)") {
        foreach ($c in $old) { docker update --restart=no $c *> $null; docker stop $c *> $null }
        Ok "Old AI setup stopped (nothing deleted)"
    }
}

# ---------------------------------------------------------------- 2. settings
function Read-Env { if (Test-Path $ENVF) { [System.IO.File]::ReadAllLines($ENVF) } else { [System.IO.File]::ReadAllLines((Join-Path $ROOT ".env.example")) } }
function Get-EnvValue($key) { foreach ($l in (Read-Env)) { if ($l -match "^\s*$key=(.*)$") { return $Matches[1].Trim() } }; return "" }
function Set-EnvValues([hashtable]$vals) {
    $lines = [System.Collections.Generic.List[string]](Read-Env)
    foreach ($k in $vals.Keys) {
        $i = -1
        for ($j = 0; $j -lt $lines.Count; $j++) { if ($lines[$j] -match "^\s*$k=") { $i = $j; break } }
        if ($i -ge 0) { $lines[$i] = "$k=$($vals[$k])" } else { $lines.Add("$k=$($vals[$k])") }
    }
    [System.IO.File]::WriteAllLines($ENVF, $lines, (New-Object System.Text.UTF8Encoding($false)))   # no BOM: Docker can't read one
}
function Test-Sheet($url, $key) {
    try {
        $body = [Text.Encoding]::UTF8.GetBytes((@{ action = "getAll"; key = $key } | ConvertTo-Json -Compress))
        $r = Invoke-RestMethod -Method Post -Uri $url -Body $body -ContentType "text/plain;charset=utf-8" -TimeoutSec 120
        if ($r.ok -eq $false) { return "Sheet said: " + $r.error }
        return "ok:" + @($r.tasks).Count + " to-dos, " + @($r.projects).Count + " projects"
    } catch { return "Could not reach it: " + $_.Exception.Message }
}
function Tg($token, $method, $data) {
    $body = [Text.Encoding]::UTF8.GetBytes(($data | ConvertTo-Json -Compress))
    Invoke-RestMethod -Method Post -Uri "https://api.telegram.org/bot$token/$method" -Body $body -ContentType "application/json; charset=utf-8" -TimeoutSec 40
}

Say "[2/6] Your settings (press Enter to keep the value in [brackets])"
$sheet = Get-EnvValue "HQ_SHEET_URL"; $key = Get-EnvValue "HQ_KEY"
$tg = Get-EnvValue "TELEGRAM_BOT_TOKEN"; $chat = Get-EnvValue "TELEGRAM_CHAT_ID"
if ($sheet -match "XXXX") { $sheet = "" }; if ($key -match "same-KEY") { $key = "" }

while ($true) {
    Write-Host "  Google Sheet link: HQ -> PM tab -> Settings, the link ending in /exec"
    do { $sheet = Ask "Sheet /exec link" $sheet } until ($sheet -match "^https://script\.google\.com/.+/exec$" -or (Warn "It must start with https://script.google.com and end with /exec"))
    Write-Host "  The KEY (password) from Code.gs - the same one you typed in PM Settings"
    do { $key = Ask "KEY" $key } until ($key)
    Write-Host "  Checking the Sheet..." -NoNewline
    $t = Test-Sheet $sheet $key; Write-Host ""
    if ($t -like "ok:*") { Ok ("Sheet connected: " + $t.Substring(3)); break }
    Warn $t
    if (-not (YesNo "Try again?")) { Warn "Keeping it anyway. Fix it later by running SETUP.bat again."; break }
}

Write-Host ""
Write-Host "  Telegram bot: in Telegram open @BotFather, send /newbot, pick a name, copy the token it gives you."
Write-Host "  (You can reuse the bot from the old AI setup.)"
while ($true) {
    $tg = Ask "Telegram bot token" $tg
    if (-not $tg) { Warn "No token: skipping Telegram. Run SETUP.bat again to add it."; break }
    try { $me = Tg $tg "getMe" @{}; Ok ("Bot found: @" + $me.result.username); break }
    catch { Warn "That token didn't work. Copy it again from @BotFather."; $tg = "" }
}
if ($tg) {
    Tg $tg "deleteWebhook" @{} | Out-Null
    if (-not $chat -or -not (YesNo "Keep sending to chat $chat?")) {
        $chat = ""
        Write-Host "  Now open Telegram and send any message (like 'hi') to @$($me.result.username)."
        Write-Host "  Waiting for it" -NoNewline
        for ($i = 0; $i -lt 40 -and -not $chat; $i++) {
            try { $u = Tg $tg "getUpdates" @{ timeout = 5 } } catch { $u = $null }
            $m = @($u.result) | Where-Object { $_.message } | Select-Object -Last 1
            if ($m) { $chat = [string]$m.message.chat.id; Tg $tg "getUpdates" @{ offset = ($m.update_id + 1) } | Out-Null }
            else { Write-Host "." -NoNewline }
        }
        Write-Host ""
        if (-not $chat) { $chat = Ask "Didn't see a message. Paste your chat id (or Enter to skip)" }
    }
    if ($chat) {
        try { Tg $tg "sendMessage" @{ chat_id = $chat; text = "Mayafx HQ desktop is connected. Briefs come at 9 AM, 2 PM and 8 PM, reminders as they are due." } | Out-Null; Ok "Telegram connected (chat $chat) - check your phone" }
        catch { Warn "Could not send to chat $chat. Run SETUP.bat again to fix it." }
    }
}
Set-EnvValues @{ HQ_SHEET_URL = $sheet; HQ_KEY = $key; TELEGRAM_BOT_TOKEN = $tg; TELEGRAM_CHAT_ID = $chat }
Ok "Saved in $ENVF (keep this file private)"

# ---------------------------------------------------------------- 3. start n8n
Say "[3/6] Starting n8n (first time downloads about 500 MB)..."
docker compose up -d --force-recreate
if ($LASTEXITCODE -ne 0) { Stop-Setup "Docker could not start n8n. See the message above, then run SETUP.bat again." }
Write-Host "  Waiting for n8n" -NoNewline
$up = $false
for ($i = 0; $i -lt 40 -and -not $up; $i++) {
    try { Invoke-WebRequest "http://localhost:5678/healthz" -UseBasicParsing -TimeoutSec 5 | Out-Null; $up = $true } catch { Start-Sleep 3; Write-Host "." -NoNewline }
}
Write-Host ""
if (-not $up) { Stop-Setup "n8n did not start. Run SETUP.bat again in a minute." }
Ok "n8n is running"

# ---------------------------------------------------------------- 4. workflows
Say "[4/6] Loading the Briefs and Reminders workflows..."
docker exec mayafx-hq-n8n n8n import:workflow --separate --input=/workflows
if ($LASTEXITCODE -ne 0) { Stop-Setup "Could not load the workflows. Run SETUP.bat again." }
docker exec mayafx-hq-n8n n8n update:workflow --all --active=true
docker restart mayafx-hq-n8n | Out-Null
Ok "Workflows loaded and turned on"

# ---------------------------------------------------------------- 5. keep it running
Say "[5/6] Keep it running"
if (YesNo "Stop this PC from sleeping when plugged in? (briefs only go out while it's awake)") {
    powercfg /change standby-timeout-ac 0; Ok "Sleep turned off (plugged in)"
}
Write-Host "  n8n starts by itself whenever Docker Desktop is running."
Write-Host "  Check once: Docker Desktop -> Settings -> General -> 'Start Docker Desktop when you sign in' is ticked."

# ---------------------------------------------------------------- 6. done
Say "[6/6] Done!" "Green"
$msg = @"
MAYAFX HQ DESKTOP - what's running
==================================
- Briefs to Telegram at 9 AM (plan), 2 PM (check-in), 8 PM (wrap-up)
- To-do reminders to Telegram within 5 minutes of 'Remind me at'
  (set them in PM or in the HQ AI tab: "remind me tomorrow 10am to ...")

n8n editor (this PC only): http://localhost:5678
  First visit asks you to make an n8n account - that's local, only on this PC.
  Change brief times: open "HQ - Briefs" -> Schedule node.

Changed your Sheet link, KEY or bot? Run SETUP.bat again.
Your Apps Script still emails 9/2/8 summaries. To get only Telegram, set
DIGEST_HOURS = [] in Code.gs and deploy a new version.
"@
Set-Content (Join-Path $ROOT "MY-HQ-DESKTOP.txt") $msg
Write-Host $msg
Read-Host "Press Enter to close"
