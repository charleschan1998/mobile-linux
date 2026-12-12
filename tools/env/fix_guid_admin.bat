@echo off
setlocal enabledelayedexpansion
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo [ERROR] Right-click this file and choose "Run as administrator"
    pause
    exit /b 1
)

set "ENUMKEY=SYSTEM\CurrentControlSet\Enum\USB\VID_18D1&PID_D00D\D66AAEE8"
set "PARAMKEY=HKLM\%ENUMKEY%\Device Parameters"

echo [1/4] Taking ownership of registry key...
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; $p='%ENUMKEY%'; $k=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($p,[Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,[System.Security.AccessControl.RegistryRights]::ChangePermissions); $a=$k.GetAccessControl(); $a.SetOwner([System.Security.Principal.NTAccount]'Administrators'); $k.SetAccessControl($a); $a=$k.GetAccessControl(); $a.AddAccessRule((New-Object System.Security.AccessControl.RegistryAccessRule('Administrators','FullControl','ContainerInherit','None','Allow'))); $k.SetAccessControl($a); $k.Close(); Write-Host '    ACL updated'"
echo     exit code: %errorlevel%

echo [2/4] Writing standard WinUSB GUID...
reg add "%PARAMKEY%" /v DeviceInterfaceGUIDs /t REG_MULTI_SZ /d "{dee824ef-729b-4a0e-9c14-b7117d33a817}" /f
echo     exit code: %errorlevel%

echo [3/4] Verifying:
reg query "%PARAMKEY%" /v DeviceInterfaceGUIDs

echo [4/4] Rescanning...
pnputil /scan-devices >nul 2>&1

echo.
echo --- fastboot devices ---
"C:\Users\85254\WorkBuddy\2026-12-09-20-01-45\miflash\miflash_unlock_7.6.727.43\fastboot.exe" devices
echo --- end ---
echo.
echo If empty: unplug USB, wait 5 seconds, plug back in, then report to WorkBuddy.
pause
