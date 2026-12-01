@echo off
rem Starts the bridge automatically when Windows starts (minimised)
set S=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\Mayafx Printer Bridge.bat
echo @start "" /min cmd /c "cd /d "%~dp0" ^&^& "Start Printer Bridge.bat"" > "%S%"
echo Done. The bridge will start with Windows.
pause
