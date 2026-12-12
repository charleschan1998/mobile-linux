@echo off
setlocal
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo [ERROR] Right-click and choose "Run as administrator"
    pause
    exit /b 1
)

echo [1/3] Removing broken device node...
pnputil /remove-device "USB\VID_18D1&PID_D00D\D66AAEE8"
echo     exit code: %errorlevel%
timeout /t 3 /nobreak >nul

echo [2/3] Rescanning hardware...
pnputil /scan-devices
echo     exit code: %errorlevel%
timeout /t 3 /nobreak >nul

echo [3/3] Device status:
powershell -NoProfile -Command "Get-PnpDevice | Where-Object { $_.InstanceId -match '18D1&PID_D00D' } | Select-Object Status,Problem,InstanceId | Format-Table -AutoSize"
echo.
echo --- fastboot devices ---
"C:\Users\85254\WorkBuddy\2026-12-09-20-01-45\miflash\miflash_unlock_7.6.727.43\fastboot.exe" devices
echo --- end ---
pause
