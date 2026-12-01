# Mayafx HQ - LAPTOP AI setup (the faster AI brain + chat page). Safe to run again any time.
. (Join-Path $PSScriptRoot "common.ps1")
$DIR = Join-Path $HQ "laptop-ai"
$Host.UI.RawUI.WindowTitle = "Mayafx HQ - Laptop AI setup"

if (-not (Test-Path (Join-Path $HQ "shared\Modelfile"))) {
    Stop-Setup "The 'shared' folder (AI personality + studio knowledge) is missing from $HQ."
}

Ensure-Docker
$files = Get-ComposeFiles $DIR
$ts = Ensure-Tailscale

Say "[1/4] Starting the AI and chat page..."
docker compose @files up -d
if ($LASTEXITCODE -ne 0) { Stop-Setup "Docker could not start the AI. See the message above." }

Say "[2/4] AI model (about 2.5 GB, only the first time)..."
docker exec mayafx-ollama ollama pull qwen3:4b
Say "[3/4] Knowledge-search model..."
docker exec mayafx-ollama ollama pull nomic-embed-text
Say "[4/4] Building the mayafx-hq brain..."
docker exec mayafx-ollama ollama create mayafx-hq -f /hq/Modelfile
if ($LASTEXITCODE -eq 0) { Ok "mayafx-hq brain ready" } else { Warn "Could not build the AI brain - run this setup again." }

# Let the desktop reach this AI over Tailscale only (not the whole Wi-Fi).
if (-not (Get-NetFirewallRule -DisplayName "Mayafx HQ AI (Tailscale)" -ErrorAction SilentlyContinue)) {
    Write-Host "  Windows will ask for permission once, to let the desktop reach this AI over Tailscale."
    Start-Process powershell -Verb RunAs -Wait -ArgumentList '-NoProfile -Command "New-NetFirewallRule -DisplayName ''Mayafx HQ AI (Tailscale)'' -Direction Inbound -Protocol TCP -LocalPort 11434 -RemoteAddress 100.64.0.0/10 -Action Allow | Out-Null"'
}

$ip = $ts.Self.TailscaleIPs[0]
$msg = @"
LAPTOP AI READY
===============
Type this into the DESKTOP setup when it asks for the laptop address:
  $ip

Chat page on this laptop: http://localhost:3000
"@
Set-Content (Join-Path $HQ "LAPTOP-ADDRESS.txt") $msg
Say $msg "Green"
Start-Process "http://localhost:3000"
Read-Host "Press Enter to close"
