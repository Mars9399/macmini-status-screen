@echo off
setlocal
cd /d "%~dp0..\.."
if exist "%~dp0macstatus-windows.exe" (
  start "" "%~dp0macstatus-windows.exe"
  exit /b 0
)
if exist "%~dp0..\windows-build\macstatus-windows.exe" (
  start "" "%~dp0..\windows-build\macstatus-windows.exe"
  exit /b 0
)
echo macstatus-windows.exe not found. Build windows-gui with: cargo build --release
pause
