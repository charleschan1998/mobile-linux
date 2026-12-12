# 给 USB 直连的 lmi 设备开启完整出网（WinNAT 方案）
# 用法：右键「以管理员身份运行 PowerShell」，然后执行
#   powershell -ExecutionPolicy Bypass -File .\enable-nat.ps1
# 撤销：powershell -ExecutionPolicy Bypass -File .\enable-nat.ps1 -Undo

param([switch]$Undo)

$ErrorActionPreference = 'Stop'
$NAT_NAME = 'lmi-nat'
$PREFIX   = '172.16.42.0/24'
$DEV_IP   = '172.16.42.2'

function Say($m) { Write-Host "[lmi-nat] $m" }

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "请以管理员身份运行本脚本。" -ForegroundColor Red
    exit 1
}

if ($Undo) {
    Say '移除 NAT 规则...'
    Get-NetNat -Name $NAT_NAME -ErrorAction SilentlyContinue | Remove-NetNat -Confirm:$false
    Say '已撤销。设备侧默认路由需要自己删：ip route del default'
    exit 0
}

# 1) 定位 USB 直连网卡
$ip = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -eq $DEV_IP }
if (-not $ip) { Write-Host "找不到持有 $DEV_IP 的网卡，设备没连上？" -ForegroundColor Red; exit 1 }
$ifIndex = $ip.InterfaceIndex
$ifAlias = $ip.InterfaceAlias
Say "USB 直连网卡: $ifAlias (ifIndex=$ifIndex)"

# 2) 删掉经由手机的错误默认路由（udhcpd 会下发 router 172.16.42.1，把 Windows 流量往手机送）
Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
    Where-Object { $_.NextHop -eq '172.16.42.1' } |
    ForEach-Object {
        Say "删除错误默认路由 -> $($_.NextHop) ($($_.InterfaceAlias))"
        Remove-NetRoute -DestinationPrefix $_.DestinationPrefix -InterfaceIndex $_.InterfaceIndex -NextHop $_.NextHop -Confirm:$false -ErrorAction SilentlyContinue
    }

# 3) 启动 WinNAT
Say '启动 WinNat 服务...'
Set-Service -Name WinNat -StartupType Automatic -ErrorAction SilentlyContinue
if ((Get-Service WinNat).Status -ne 'Running') { Start-Service WinNat }
Start-Sleep -Seconds 1

# 4) 建 NAT（同一个 prefix 只允许一个实例，先清同名）
Get-NetNat -Name $NAT_NAME -ErrorAction SilentlyContinue | Remove-NetNat -Confirm:$false
Say "创建 NAT: $NAT_NAME  internal=$PREFIX"
New-NetNat -Name $NAT_NAME -InternalIPInterfaceAddressPrefix $PREFIX | Out-Null

# 5) 确认
Say '--- 当前 NAT ---'
Get-NetNat | Format-Table Name,InternalIPInterfaceAddressPrefix,Active -AutoSize | Out-String -Width 120 | Write-Host
Say '完成。设备侧执行下面两行即可出网：'
Write-Host "  sudo ip route add default via $DEV_IP" -ForegroundColor Green
Write-Host "  echo 'nameserver 223.5.5.5' | sudo tee /etc/resolv.conf" -ForegroundColor Green
