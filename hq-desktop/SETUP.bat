@echo off
rem Mayafx HQ - DESKTOP setup. Double-click it. Safe to run again any time.
rem Installs Docker Desktop if needed, asks 4 questions, starts n8n with the Telegram briefs + reminders.
net session >nul 2>&1
if %errorlevel% neq 0 (
  echo Asking Windows for permission to install...
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup\setup.ps1"
