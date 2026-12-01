# Mayafx HQ - shared helpers for the laptop and desktop setup scripts (ASCII only, Windows PowerShell 5.1)
$ErrorActionPreference = "Continue"
$HQ   = Split-Path $PSScriptRoot -Parent          # ...\hq-ai
$ENVF = Join-Path $HQ ".env"
$TS   = Join-Path $env:ProgramFiles "Tailscale\tailscale.exe"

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

# ---------------------------------------------------------------- Docker
function Test-DockerEngine { docker info *> $null; return ($LASTEXITCODE -eq 0) }

function Ensure-Docker {
    Say "Checking Docker Desktop..."
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
        Warn "Docker Desktop is not installed."
        if (YesNo "Install it now with winget?") {
            winget install -e --id Docker.DockerDesktop
            Stop-Setup "Docker Desktop was installed. RESTART the PC, open Docker Desktop once (accept its terms, skip sign-in), then run this setup again."
        }
        Stop-Setup "Install Docker Desktop from docker.com, then run this setup again."
    }
    if (-not (Test-DockerEngine)) {
        $exe = Join-Path $env:ProgramFiles "Docker\Docker\Docker Desktop.exe"
        if (Test-Path $exe) { Start-Process $exe }
        Write-Host "  Starting Docker Desktop (can take 1-2 minutes)..." -NoNewline
        for ($i = 0; $i -lt 60 -and -not (Test-DockerEngine); $i++) { Start-Sleep 5; Write-Host "." -NoNewline }
        Write-Host ""
        if (-not (Test-DockerEngine)) { Stop-Setup "Docker did not start. Open Docker Desktop, wait until it says 'Engine running', then run this again." }
    }
    Ok "Docker is running"
}

# Use the NVIDIA GPU when there is one; otherwise run on the CPU (slower but works).
function Get-ComposeFiles($dir) {
    $f = @("-f", (Join-Path $dir "docker-compose.yml"))
    if (Get-Command nvidia-smi -ErrorAction SilentlyContinue) { $f += @("-f", (Join-Path $dir "gpu.yml")); Ok "NVIDIA GPU found - AI will use it" }
    else { Warn "No NVIDIA GPU found - AI will run on the CPU (slower)" }
    return $f
}

# ---------------------------------------------------------------- Tailscale (free private network: phone <-> laptop <-> desktop)
function Ensure-Tailscale {
    Say "Checking Tailscale..."
    if (-not (Test-Path $TS)) {
        Warn "Tailscale is not installed."
        winget install -e --id Tailscale.Tailscale
        if (-not (Test-Path $TS)) { Stop-Setup "Install Tailscale from tailscale.com/download, then run this setup again." }
    }
    $st = Get-TsStatus
    if (-not $st -or $st.BackendState -ne "Running") {
        Write-Host "  A browser will open. Sign in to Tailscale (use the SAME account on laptop, desktop and phone)."
        & $TS up
        $st = Get-TsStatus
    }
    if (-not $st -or $st.BackendState -ne "Running") { Stop-Setup "Tailscale is not signed in. Open Tailscale from the tray, sign in, then run this again." }
    Ok ("Tailscale connected as " + $st.Self.HostName + " (" + $st.Self.TailscaleIPs[0] + ")")
    return $st
}
function Get-TsStatus { try { (& $TS status --json 2>$null | Out-String | ConvertFrom-Json) } catch { $null } }

# ---------------------------------------------------------------- .env (UTF-8 without BOM, Docker can't read a BOM)
function Read-Env {
    $src = if (Test-Path $ENVF) { $ENVF } else { Join-Path $HQ ".env.example" }
    return [System.IO.File]::ReadAllLines($src)
}
function Get-EnvValue($lines, $key) {
    foreach ($l in $lines) { if ($l -match "^\s*$key=(.*)$") { return $Matches[1].Trim() } }
    return ""
}
function Set-EnvValues([hashtable]$vals) {
    $lines = [System.Collections.Generic.List[string]](Read-Env)
    foreach ($k in $vals.Keys) {
        $i = -1
        for ($j = 0; $j -lt $lines.Count; $j++) { if ($lines[$j] -match "^\s*$k=") { $i = $j; break } }
        if ($i -ge 0) { $lines[$i] = "$k=$($vals[$k])" } else { $lines.Add("$k=$($vals[$k])") }
    }
    [System.IO.File]::WriteAllLines($ENVF, $lines, (New-Object System.Text.UTF8Encoding($false)))
}
function Is-Placeholder($v) { [string]::IsNullOrWhiteSpace($v) -or $v -match "XXXX|same-KEY|192\.168\.1\.50" }
