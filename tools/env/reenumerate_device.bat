@echo off
setlocal enabledelayedexpansion
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo [ERROR] Right-click and choose "Run as administrator"
    pause
    exit /b 1
)

set "INST=USB\VID_18D1&PID_D00D\D66AAEE8"

echo [1/3] Disabling device node...
pnputil /disable-device "%INST%"
echo     exit code: %errorlevel%
timeout /t 2 /nobreak >nul

echo [2/3] Enabling device node...
pnputil /enable-device "%INST%"
echo     exit code: %errorlevel%
timeout /t 3 /nobreak >nul

echo [3/3] Checking...
reg query "HKLM\SYSTEM\CurrentControlSet\Enum\%INST%\Device Parameters" /v DeviceInterfaceGUIDs
echo.
echo --- fastboot devices ---
"C:\Users\85254\WorkBuddy\2026-12-09-20-01-45\miflash\miflash_unlock_7.6.727.43\fastboot.exe" devices
echo --- end ---
pause
