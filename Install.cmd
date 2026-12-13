@echo off
if exist "%~dp0HomelabLauncher-Setup.exe" (
  start "" "%~dp0HomelabLauncher-Setup.exe"
  exit /b 0
)
if exist "%~dp0dist\HomelabLauncher-Setup.exe" (
  start "" "%~dp0dist\HomelabLauncher-Setup.exe"
  exit /b 0
)
echo Download HomelabLauncher-Setup.exe from the GitHub Releases page or build it with Build-Setup.ps1.
pause
exit /b 1
