@echo off
setlocal enabledelayedexpansion
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo [ERROR] Right-click and choose "Run as administrator"
    pause
    exit /b 1
)

set "INST=USB\VID_18D1&PID_D00D\D66AAEE8"
set "ENUMKEY=SYSTEM\CurrentControlSet\Enum\USB\VID_18D1&PID_D00D\D66AAEE8"
set "PARAMKEY=HKLM\%ENUMKEY%\Device Parameters"
set "FB=C:\Users\85254\WorkBuddy\2026-12-09-20-01-45\miflash\miflash_unlock_7.6.727.43\fastboot.exe"

echo ============================================
echo Step 1/5: Remove broken device node
echo ============================================
pnputil /remove-device "%INST%"
timeout /t 3 /nobreak >nul
pnputil /scan-devices >nul 2>&1
timeout /t 4 /nobreak >nul
powershell -NoProfile -Command "Get-PnpDevice | Where-Object { $_.InstanceId -match '18D1&PID_D00D' } | Select-Object Status,Problem | Format-Table -AutoSize"

echo ============================================
echo Step 2/5: Take ownership of registry key
echo ============================================
powershell -NoProfile -ExecutionPolicy Bypass -Command "$p='%ENUMKEY%'; $k=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($p,[Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,[System.Security.AccessControl.RegistryRights]::ChangePermissions); $a=$k.GetAccessControl(); $a.SetOwner([System.Security.Principal.NTAccount]'Administrators'); $k.SetAccessControl($a); $a=$k.GetAccessControl(); $a.AddAccessRule((New-Object System.Security.AccessControl.RegistryAccessRule('Administrators','FullControl','ContainerInherit','None','Allow'))); $k.SetAccessControl($a); $k.Close(); Write-Host '    ACL ok'"

echo ============================================
echo Step 3/5: Write standard WinUSB GUID
echo ============================================
reg add "%PARAMKEY%" /v DeviceInterfaceGUIDs /t REG_MULTI_SZ /d "{dee824ef-729b-4a0e-9c14-b7117d33a817}" /f
reg query "%PARAMKEY%" /v DeviceInterfaceGUIDs

echo ============================================
echo Step 4/5: Disable + Enable device node (re-register interface)
echo ============================================
pnputil /disable-device "%INST%"
timeout /t 2 /nobreak >nul
pnputil /enable-device "%INST%"
timeout /t 4 /nobreak >nul
powershell -NoProfile -Command "Get-PnpDevice | Where-Object { $_.InstanceId -match '18D1&PID_D00D' } | Select-Object Status,Problem | Format-Table -AutoSize"

echo ============================================
echo Step 5/5: Test fastboot
echo ============================================
echo --- miflash fastboot ---
"%FB%" devices
echo --- google fastboot ---
"C:\Users\85254\WorkBuddy\2026-12-09-20-01-45\miflash\miflash_unlock_7.6.727.43\fastboot.exe" devices -l
echo.
echo ============================================
echo If list is still empty, tell WorkBuddy the output above.
echo ============================================
pause
