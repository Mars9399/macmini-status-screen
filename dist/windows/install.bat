@echo off
setlocal
set DEST=%LOCALAPPDATA%\UsartStatus
mkdir "%DEST%" 2>nul
copy /Y "%~dp0usart-status.exe" "%DEST%\usart-status.exe" >nul
copy /Y "%~dp0config.json" "%DEST%\config.json" >nul
schtasks /Create /F /TN UsartStatus /SC ONLOGON /TR "\"%DEST%\usart-status.exe\" -config \"%DEST%\config.json\""
start "" "%DEST%\usart-status.exe" -config "%DEST%\config.json"
echo 已安装到 %DEST% ，登录后自动启动。串口在 config.json 的 port 字段。
