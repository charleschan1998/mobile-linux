@echo off
setlocal enabledelayedexpansion
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo [ERROR] Right-click and choose "Run as administrator"
    pause
    exit /b 1
)

set "INST=USB\VID_18D1&PID_D00D\D66AAEE8"
set "INF=C:\Users\85254\WorkBuddy\2026-12-09-20-01-45\miflash\miflash_unlock_7.6.727.43\driver\win10\android_winusb.inf"
set "FB=C:\Users\85254\WorkBuddy\2026-12-09-20-01-45\miflash\miflash_unlock_7.6.727.43\fastboot.exe"

echo ==========================================
echo Step 1/5: Remove broken device node
echo ==========================================
pnputil /remove-device "%INST%"
timeout /t 3 /nobreak >nul

echo ==========================================
echo Step 2/5: Delete old libwdi driver package
echo ==========================================
pnputil /delete-driver oem57.inf /uninstall /force
echo     exit code: %errorlevel%
timeout /t 2 /nobreak >nul

echo ==========================================
echo Step 3/5: Install Xiaomi signed driver
echo ==========================================
pnputil /add-driver "%INF%" /install
echo     exit code: %errorlevel%
timeout /t 2 /nobreak >nul

echo ==========================================
echo Step 4/5: Rescan hardware
echo ==========================================
pnputil /scan-devices
timeout /t 5 /nobreak >nul
powershell -NoProfile -Command "Get-PnpDevice | Where-Object { $_.InstanceId -match '18D1&PID_D00D' } | Select-Object Status,Problem,FriendlyName | Format-Table -AutoSize"

echo ==========================================
echo Step 5/5: Test fastboot
echo ==========================================
echo --- fastboot devices ---
"%FB%" devices
echo --- end ---
echo.
echo ==========================================
echo Report the output above to WorkBuddy.
echo ==========================================
pause
