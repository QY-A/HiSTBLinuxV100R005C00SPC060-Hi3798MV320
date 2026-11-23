@echo off
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0ttl-capture.ps1" -Seconds 25
echo.
pause
