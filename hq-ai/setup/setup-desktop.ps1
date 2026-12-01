# Mayafx HQ - DESKTOP setup (AI server + n8n + backup AI). Safe to run again any time.
param([switch]$RestartOnly)
. (Join-Path $PSScriptRoot "common.ps1")
$DIR = Join-Path $HQ "desktop"
$Host.UI.RawUI.WindowTitle = "Mayafx HQ - Desktop setup"

if (-not (Test-Path (Join-Path $HQ "shared\Modelfile"))) {
    Stop-Setup "The 'shared' folder (AI personality + studio knowledge) is missing from $HQ. Copy the whole hq-ai folder from the setup zip, then run this again."
}

Ensure-Docker
$files = Get-ComposeFiles $DIR

if ($RestartOnly) {
    docker compose @files up -d --force-recreate hq-ai
    Ok "HQ AI restarted"; Read-Host "Press Enter to close"; exit 0
}

$ts = Ensure-Tailscale

# ---------------------------------------------------------------- settings
Say "Your settings (press Enter to keep the value in [brackets])"
$e = Read-Env
$sheet = Get-EnvValue $e "HQ_SHEET_URL"; $key = Get-EnvValue $e "HQ_KEY"
$lap = Get-EnvValue $e "LAPTOP_OLLAMA_URL"; $tg = Get-EnvValue $e "TELEGRAM_BOT_TOKEN"
if (Is-Placeholder $sheet) { $sheet = "" }; if (Is-Placeholder $key) { $key = "" }; if (Is-Placeholder $lap) { $lap = "" }

Write-Host "  1) Google Sheet link: HQ app -> Settings -> the link ending in /exec"
do { $sheet = Ask "Sheet /exec link" $sheet } until ($sheet -match "^https://script\.google\.com/.+/exec$" -or (Warn "Must start with https://script.google.com and end with /exec") )
Write-Host "  2) The KEY (password) from Code.gs - same one you typed in HQ Settings"
do { $key = Ask "KEY" $key } until ($key)

Write-Host "  3) Laptop AI (faster). On the laptop, SETUP-LAPTOP showed its Tailscale address, like 100.x.y.z"
Write-Host "     Leave empty to use only this desktop's AI."
$lapIp = $lap -replace "^http://", "" -replace ":11434/?$", ""
$lapIp = Ask "Laptop Tailscale address" $lapIp
$lap = if ($lapIp) { "http://" + $lapIp + ":11434" } else { "" }

Write-Host "  4) Telegram bot token: in Telegram message @BotFather, send /newbot, copy the token."
Write-Host "     Leave empty to skip Telegram for now."
$tg = Ask "Telegram bot token" $tg

Set-EnvValues @{ HQ_SHEET_URL = $sheet; HQ_KEY = $key; LAPTOP_OLLAMA_URL = $lap; TELEGRAM_BOT_TOKEN = $tg; HQ_MODEL = "mayafx-hq" }
Ok "Saved to $ENVF (keep this file private)"

# ---------------------------------------------------------------- start everything
Say "[1/5] Starting HQ AI, n8n and the backup AI..."
docker compose @files up -d
if ($LASTEXITCODE -ne 0) { Stop-Setup "Docker could not start the services. See the message above." }
Ok "Services running"

Say "[2/5] AI model (about 2.5 GB, only the first time)..."
docker exec mayafx-ollama ollama pull qwen3:4b
docker exec mayafx-ollama ollama create mayafx-hq -f /hq/Modelfile
if ($LASTEXITCODE -eq 0) { Ok "mayafx-hq brain ready" } else { Warn "Could not build the AI brain - run this setup again later." }

Say "[3/5] n8n workflows..."
$flag = Join-Path $DIR ".n8n-imported"
if (Test-Path $flag) { Ok "Already imported" } else {
    Start-Sleep 15
    docker exec mayafx-n8n n8n import:workflow --separate --input=/workflows
    if ($LASTEXITCODE -eq 0) { Set-Content $flag "imported"; Ok "Imported 4 workflows" } else { Warn "Import failed - run this setup again in a minute." }
}

Say "[4/5] Secure https link for HQ (Tailscale)..."
& $TS serve --bg 8787
$name = ($ts.Self.DNSName).TrimEnd(".")
$aiUrl = "https://$name"
Ok "HQ AI link: $aiUrl"

# ---------------------------------------------------------------- one-time extras
Say "[5/5] Finishing touches"
$e = Read-Env
if ($tg -and -not (Get-EnvValue $e "TELEGRAM_CHAT_ID")) {
    docker compose @files up -d --force-recreate hq-ai | Out-Null
    Write-Host "  Open Telegram and send any message to your new bot. It replies with your chat id."
    $cid = Ask "Paste the chat id (or Enter to skip)"
    if ($cid) { Set-EnvValues @{ TELEGRAM_CHAT_ID = $cid }; Ok "Telegram connected" }
}
if (-not (Get-EnvValue (Read-Env) "N8N_API_KEY")) {
    Write-Host "  n8n is opening in your browser. Create your n8n account, then:"
    Write-Host "  Settings -> n8n API -> Create an API key -> copy it."
    Write-Host "  Also turn ON the workflows: Briefs, To-do Reminders, Send Telegram."
    Start-Process "http://localhost:5678"
    $nk = Ask "Paste the n8n API key (or Enter to skip)"
    if ($nk) { Set-EnvValues @{ N8N_API_KEY = $nk }; Ok "n8n connected" }
}
if (YesNo "Stop this PC from sleeping when plugged in? (the AI must stay on)") {
    powercfg /change standby-timeout-ac 0; Ok "Sleep turned off (plugged in)"
}

docker compose @files up -d --force-recreate hq-ai | Out-Null
Start-Sleep 5
try { $h = Invoke-RestMethod "http://localhost:8787/api/health" -TimeoutSec 10; Ok ("Health: ai=" + ($h.ai -join ", ") + "  sheet=" + $h.sheet + "  telegram=" + $h.telegram + "  n8n tools=" + $h.n8n_tools) }
catch { Warn "HQ AI did not answer yet. Check again in a minute: http://localhost:8787/api/health" }

$links = @"
MAYAFX HQ AI - your links
=========================
HQ AI link (paste in HQ -> Settings -> HQ AI -> Save & test):
  $aiUrl
Health check (this PC):  http://localhost:8787/api/health
n8n (this PC):           http://localhost:5678

Phone: install Tailscale from the Play Store and sign in with the SAME account.
Then open HQ on the phone - the AI tab works anywhere.
"@
$out = Join-Path $HQ "MY-HQ-LINKS.txt"
Set-Content $out $links
Say $links "Green"
Write-Host "  (Saved in $out)"
Read-Host "Press Enter to close"
