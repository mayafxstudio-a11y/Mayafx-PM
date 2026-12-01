@echo off
rem Restart HQ AI after changing .env
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\setup\setup-desktop.ps1" -RestartOnly
