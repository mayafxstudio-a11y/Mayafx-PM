@echo off
rem Makes Mayafx-HQ-Desktop-Setup.zip (includes the private 'shared' folder, never your .env).
rem Copy the zip to the desktop PC (USB / Google Drive), unzip, double-click SETUP-DESKTOP.bat.
cd /d "%~dp0"
powershell -NoProfile -Command "$s=Join-Path $env:TEMP 'mayafx-pack\hq-ai'; Remove-Item (Split-Path $s) -Recurse -Force -EA 0; robocopy . $s /E /XF .env *.zip MY-HQ-LINKS.txt LAPTOP-ADDRESS.txt .n8n-imported /NFL /NDL /NJH /NJS | Out-Null; Compress-Archive -Path $s -DestinationPath 'Mayafx-HQ-Desktop-Setup.zip' -Force; Remove-Item (Split-Path $s) -Recurse -Force"
echo.
echo Made: %~dp0Mayafx-HQ-Desktop-Setup.zip
pause
