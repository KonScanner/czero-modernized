@echo off
rem czero-modernized installer for Windows: runs install.ps1 with PowerShell.
rem Arguments pass through, for example: install.bat -Uninstall
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
echo.
pause
