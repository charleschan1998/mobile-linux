$ErrorActionPreference = 'SilentlyContinue'
$log = 'C:\Users\85254\WorkBuddy\2026-12-09-20-01-45\usb-watch.log'
"=== usb-watch 启动 $(Get-Date -Format 'HH:mm:ss') ===" | Out-File -FilePath $log -Encoding utf8

function Snap {
    $r = @{}
    $devs = Get-PnpDevice -PresentOnly | Where-Object {
        $_.InstanceId -match 'VID_18D1|VID_05C6|VID_0525|VID_2717|VID_2A70|VID_22D9|VID_0E8D'
    }
    foreach ($d in $devs) { $r[$d.InstanceId] = "$($d.Status)|$($d.Class)|$($d.FriendlyName)" }
    return $r
}

$prev = Snap
foreach ($k in $prev.Keys) { "$(Get-Date -Format 'HH:mm:ss.fff')  [初始] $k  ->  $($prev[$k])" | Out-File -Append -FilePath $log -Encoding utf8 }
if ($prev.Count -eq 0) { "$(Get-Date -Format 'HH:mm:ss.fff')  [初始] 无匹配设备" | Out-File -Append -FilePath $log -Encoding utf8 }

$deadline = (Get-Date).AddMinutes(25)
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 700
    $cur = Snap
    foreach ($k in $cur.Keys) {
        if (-not $prev.ContainsKey($k)) {
            "$(Get-Date -Format 'HH:mm:ss.fff')  [出现] $k  ->  $($cur[$k])" | Out-File -Append -FilePath $log -Encoding utf8
        } elseif ($prev[$k] -ne $cur[$k]) {
            "$(Get-Date -Format 'HH:mm:ss.fff')  [变化] $k  ->  $($cur[$k])" | Out-File -Append -FilePath $log -Encoding utf8
        }
    }
    foreach ($k in $prev.Keys) {
        if (-not $cur.ContainsKey($k)) {
            "$(Get-Date -Format 'HH:mm:ss.fff')  [消失] $k" | Out-File -Append -FilePath $log -Encoding utf8
        }
    }
    $prev = $cur
}
"=== usb-watch 结束 $(Get-Date -Format 'HH:mm:ss') ===" | Out-File -Append -FilePath $log -Encoding utf8
