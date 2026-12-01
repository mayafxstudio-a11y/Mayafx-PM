@echo off
title Mayafx Printer Bridge
cd /d "%~dp0"
where python >nul 2>nul || ( echo Python not found. Install it from python.org and tick "Add Python to PATH". & pause & exit /b )
python -m pip install --quiet --disable-pip-version-check requests paho-mqtt websocket-client
python printer_bridge.py
pause
