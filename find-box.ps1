# ============================================================
#  find-box.ps1
#  在局域网里把 TBx1-2e 找出来（按 MAC 地址匹配）
#
#  你铭牌上的 MAC 是 48:E5:33:F8:F1:61，本脚本默认就找它。
#
#  用法：
#    .\find-box.ps1                       # 扫本网段
#    .\find-box.ps1 -TimeoutMs 1500       # 慢网/无线时加长
#    .\find-box.ps1 -Mac "48-E5-33-F8-F1-61"
#
#  原理：并发 ping 整个 /24 网段 → 读 ARP 表 → 按 MAC 比对
# ============================================================
[CmdletBinding()]
param(
    [string]$Mac = '48-E5-33-F8-F1-61',
    [int]$TimeoutMs = 900
)

$ErrorActionPreference = 'Continue'

function Write-Head($t) {
    Write-Host ""
    Write-Host ("=" * 58) -ForegroundColor DarkCyan
    Write-Host "  $t" -ForegroundColor Cyan
    Write-Host ("=" * 58) -ForegroundColor DarkCyan
}

# ---------- 1. 确定本机网段 ----------
Write-Head "1. 检测本机网络"

$ipInfo = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
          Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' }

if (-not $ipInfo) {
    Write-Host "  没找到可用的 IPv4 地址，检查网线/WiFi 连接。" -ForegroundColor Red
    exit 1
}

$target = $null
foreach ($i in $ipInfo) {
    $prefix = ($i.IPAddress -split '\.')[0..2] -join '.'
    $adapter = ''
    try { $adapter = (Get-NetAdapter -InterfaceIndex $i.InterfaceIndex -ErrorAction SilentlyContinue).Name } catch {}
    Write-Host ("  {0,-16} 网段 {1}.0/24   [{2}]" -f $i.IPAddress, $prefix, $adapter) -ForegroundColor Green
    if (-not $target -and $prefix -ne '172.17' -and $prefix -ne '192.168.56') { $target = $prefix }
}

if (-not $target) { $target = ($ipInfo[0].IPAddress -split '\.')[0..2] -join '.' }
Write-Host ""
Write-Host "  将扫描：$target.1 ~ $target.254" -ForegroundColor Yellow

# ---------- 2. 并发 ping ----------
Write-Head "2. 扫描网段（约 10 秒）"

$tasks = @()
foreach ($n in 1..254) {
    $p = New-Object System.Net.NetworkInformation.Ping
    $tasks += [pscustomobject]@{
        IP   = "$target.$n"
        Task = $p.SendPingAsync("$target.$n", $TimeoutMs)
    }
}

# 等待全部完成（最多 20 秒）
$deadline = (Get-Date).AddSeconds(20)
while ((Get-Date) -lt $deadline) {
    $pending = $tasks | Where-Object { -not $_.Task.IsCompleted }
    if (-not $pending) { break }
    Start-Sleep -Milliseconds 200
}

$alive = $tasks | Where-Object { $_.Task.Status -eq 'RanToCompletion' -and $_.Task.Result.Status -eq 'Success' }
Write-Host "  存活主机：$($alive.Count) 台" -ForegroundColor Green

# ---------- 3. 读 ARP 表，匹配 MAC ----------
Write-Head "3. 按 MAC 匹配"

$macNorm = ($Mac -replace '[:\-\.]', '-').ToUpper()
Write-Host "  目标 MAC：$macNorm" -ForegroundColor Yellow
Write-Host ""

$arpRaw = arp -a 2>$null
$hit = $null
$table = @()

foreach ($line in $arpRaw) {
    # 形如：  192.168.1.50          48-e5-33-f8-f1-61     动态
    if ($line -match '^\s*(\d+\.\d+\.\d+\.\d+)\s+([0-9a-fA-F\-]{17})\s+(\S+)') {
        $ip = $matches[1]
        $m  = $matches[2].ToUpper()
        $table += [pscustomobject]@{ IP = $ip; MAC = $m; Type = $matches[3] }
        if ($m -eq $macNorm) { $hit = $ip }
    }
}

if ($hit) {
    Write-Host "  >>> 找到了！" -ForegroundColor Green
    Write-Host ""
    Write-Host "      盒子 IP : $hit" -ForegroundColor White
    Write-Host "      MAC     : $macNorm" -ForegroundColor White
    Write-Host ""
    Write-Host "  记下这个 IP，然后：" -ForegroundColor Cyan
    Write-Host "      .\platform-tools\adb.exe connect ${hit}:5555" -ForegroundColor White
    Write-Host "      .\platform-tools\adb.exe devices" -ForegroundColor White
    Write-Host ""
    Write-Host "  建议去路由器里把这个 IP 绑定成静态（DHCP 保留），免得下次变。" -ForegroundColor Gray
} else {
    Write-Host "  ARP 表里没找到 $macNorm" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  可能的原因：" -ForegroundColor Gray
    Write-Host "    1) 盒子还没接网线，或者接在别的网段/别的路由器下" -ForegroundColor Gray
    Write-Host "    2) 盒子当前是关机的（运营商盒子待机可能断网）" -ForegroundColor Gray
    Write-Host "    3) MAC 变了（刷过机的话 MAC 可能不是铭牌上那个）" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  顺便列出 ARP 表里所有设备，你自己扫一眼有没有像盒子的：" -ForegroundColor Cyan
    Write-Host ""
    Write-Host ("  {0,-16} {1,-20} {2}" -f 'IP', 'MAC', '类型') -ForegroundColor White
    Write-Host ("  " + "-" * 50) -ForegroundColor DarkGray
    foreach ($row in ($table | Sort-Object { [version]($_.IP) })) {
        Write-Host ("  {0,-16} {1,-20} {2}" -f $row.IP, $row.MAC, $row.Type) -ForegroundColor Gray
    }
    if ($table.Count -eq 0) {
        Write-Host "  (ARP 表是空的，先 ping 一下网关让表建起来)" -ForegroundColor DarkYellow
    }
}

Write-Host ""
Write-Host "提示：也可以直接在路由器管理页的 DHCP 客户端列表里找 $macNorm" -ForegroundColor DarkGray
