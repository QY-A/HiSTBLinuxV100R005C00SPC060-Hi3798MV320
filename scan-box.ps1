# ============================================================
#  scan-box.ps1 —— 探测 TBx1-2e 开放的服务
#
#  拿到 IP 之后跑，看原厂固件到底开了哪些口。
#  万一某个省份的固件开了 telnet / adb，就不用买 TTL 线了。
#
#  用法：
#    .\scan-box.ps1 -Ip 192.168.10.50
#    .\scan-box.ps1 -Ip 192.168.10.50 -All      # 扫 1-10000
#    .\scan-box.ps1                            # 不指定则先自动找盒子
# ============================================================
[CmdletBinding()]
param(
    [string]$Ip,
    [switch]$All,
    [int]$TimeoutMs = 800
)

$ErrorActionPreference = 'Continue'
function Show-Head($m) {
    Write-Host ""
    Write-Host ("=" * 60) -ForegroundColor DarkCyan
    Write-Host "  $m" -ForegroundColor Cyan
    Write-Host ("=" * 60) -ForegroundColor DarkCyan
}

# ---------- 没给 IP 就先找 ----------
if (-not $Ip) {
    Show-Head "未指定 IP，先自动找盒子"
    $mac = '48-E5-33-F8-F1-61'
    $ipInfo = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
              Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
              Select-Object -First 1
    if (-not $ipInfo) { Write-Host "  没有可用网络" -ForegroundColor Red; exit 1 }
    $prefix = ($ipInfo.IPAddress -split '\.')[0..2] -join '.'
    Write-Host "  扫描 $prefix.0/24 ..." -ForegroundColor Yellow
    $tasks = 1..254 | ForEach-Object {
        $p = New-Object System.Net.NetworkInformation.Ping
        [pscustomobject]@{ Task = $p.SendPingAsync("$prefix.$_", 600) }
    }
    [Threading.Tasks.Task]::WaitAll(($tasks | ForEach-Object { $_.Task }), 15000) | Out-Null
    Start-Sleep -Milliseconds 500
    $arp = arp -a 2>$null
    foreach ($line in $arp) {
        if ($line -match '^\s*(\d+\.\d+\.\d+\.\d+)\s+48-e5-33-f8-f1-61') { $Ip = $matches[1]; break }
    }
    if ($Ip) { Write-Host "  找到盒子: $Ip" -ForegroundColor Green }
    else {
        Write-Host "  没找到（MAC 未出现在 ARP 表）" -ForegroundColor Yellow
        Write-Host "  请手动指定: .\scan-box.ps1 -Ip 192.168.10.xx" -ForegroundColor Gray
        exit 1
    }
}

Show-Head "目标: $Ip"

# ---------- 1. 先 ping ----------
Write-Host "  [1] ICMP 探测 ... " -NoNewline
$ping = New-Object System.Net.NetworkInformation.Ping
try {
    $r = $ping.Send($Ip, 1500)
    if ($r.Status -eq 'Success') {
        Write-Host "通 (RTT $($r.RoundtripTime) ms)" -ForegroundColor Green
    } else {
        Write-Host "不通 ($($r.Status)) —— 但有些设备禁 ping，继续扫端口" -ForegroundColor Yellow
    }
} catch {
    Write-Host "失败: $($_.Exception.Message)" -ForegroundColor Red
}

# ---------- 2. 端口列表 ----------
if ($All) {
    $ports = 1..10000
    Write-Host "`n  [2] 全端口扫描 1-10000（较慢，约 2~5 分钟）" -ForegroundColor Yellow
} else {
    # 机顶盒相关的高价值端口
    $ports = @(
        21,      # FTP（有些盒子开）
        22,      # SSH
        23,      # Telnet  ← 重点
        53,      # DNS
        80,      # HTTP 管理页
        81,
        443,
        554,     # RTSP
        1935,    # RTMP
        2323,    # Telnet 备选端口  ← 重点
        5037,    # adb server（一般不在盒子上）
        5555,    # ADB over TCP  ← 重点
        7547,    # TR-069（运营商远程管理）  ← 重点
        8000,    # 常见 web
        8080,    # 常见 web
        8081,
        8082,
        8088,
        8443,
        9000,    # 有些盒子
        9090,
        9999,    # 常见 web
        10000,
        12345,
        37215,   # 某些魔百盒
        49152    # UPnP
    )
    Write-Host "`n  [2] 扫描 $($ports.Count) 个高价值端口"
}

# ---------- 3. 并发扫描 ----------
$sw = [Diagnostics.Stopwatch]::StartNew()
$open = @()
$batch = 64

for ($i = 0; $i -lt $ports.Count; $i += $batch) {
    $chunk = $ports[$i..([Math]::Min($i + $batch - 1, $ports.Count - 1))]
    $tasks = @()
    foreach ($port in $chunk) {
        $c = New-Object System.Net.Sockets.TcpClient
        $tasks += [pscustomobject]@{
            Port = $port
            Client = $c
            Task = $c.ConnectAsync($Ip, $port)
        }
    }
    foreach ($t in $tasks) {
        try {
            if ($t.Task.Wait($TimeoutMs) -and $t.Client.Connected) {
                $open += $t.Port
                Write-Host ("      端口 {0,-6} 开放" -f $t.Port) -ForegroundColor Green
            }
        } catch {}
        try { $t.Client.Close() } catch {}
    }
}
$sw.Stop()
Write-Host "`n  扫描耗时: $([math]::Round($sw.Elapsed.TotalSeconds,1)) 秒"

# ---------- 4. Banner 抓取 ----------
if ($open.Count -gt 0) {
    Show-Head "开放端口详情"
    foreach ($port in $open) {
        Write-Host ""
        Write-Host "  ── 端口 $port ──" -ForegroundColor Cyan
        try {
            $c = New-Object System.Net.Sockets.TcpClient
            $c.Connect($Ip, $port)
            $c.ReceiveTimeout = 2000
            $s = $c.GetStream()
            [byte[]]$buf = New-Object byte[] 2048
            $n = 0
            try { $n = $s.Read($buf, 0, $buf.Length) } catch {}
            if ($n -gt 0) {
                $txt = [Text.Encoding]::ASCII.GetString($buf, 0, $n)
                $txt = ($txt -replace '[^\x20-\x7E\r\n]', '.')
                Write-Host "    Banner: $($txt.Trim())" -ForegroundColor DarkYellow
            } else {
                Write-Host "    （无主动 banner，可能需要先发请求）" -ForegroundColor DarkGray
                if ($port -eq 80 -or $port -eq 8080 -or $port -eq 8000) {
                    $req = "GET / HTTP/1.0`r`nHost: $Ip`r`n`r`n"
                    $data = [Text.Encoding]::ASCII.GetBytes($req)
                    $s.Write($data, 0, $data.Length)
                    Start-Sleep -Milliseconds 300
                    try {
                        $n2 = $s.Read($buf, 0, $buf.Length)
                        if ($n2 -gt 0) {
                            $h = [Text.Encoding]::ASCII.GetString($buf, 0, $n2)
                            ($h -split "`n" | Select-Object -First 6) | ForEach-Object {
                                Write-Host "      $($_.Trim())" -ForegroundColor DarkYellow
                            }
                        }
                    } catch {}
                }
            }
            $c.Close()
        } catch {
            Write-Host "    连接失败" -ForegroundColor Red
        }
    }

    # ---------- 5. 结论 ----------
    Show-Head "结论与建议"

    if ($open -contains 5555) {
        Write-Host "  ★ 5555 开放 = ADB over TCP 可用！" -ForegroundColor Green
        Write-Host "    直接执行：" -ForegroundColor White
        Write-Host "      .\platform-tools\adb.exe connect ${Ip}:5555" -ForegroundColor White
        Write-Host "      .\platform-tools\adb.exe shell" -ForegroundColor White
        Write-Host "    → 拿到 shell 后立刻备份分区、dump DTS，不用刷机！" -ForegroundColor Yellow
    }
    if ($open -contains 23 -or $open -contains 2323) {
        Write-Host "  ★ Telnet 开放 = 可能有 root 或默认密码" -ForegroundColor Green
        Write-Host "    试：telnet $Ip" -ForegroundColor White
        Write-Host "    常见账号：root/root、root/1234、admin/admin" -ForegroundColor Gray
    }
    if ($open -contains 7547) {
        Write-Host "  ★ 7547 = TR-069 运营商远程管理（说明设备受管理，且可能暴露信息）" -ForegroundColor Yellow
    }
    if ($open -contains 22) {
        Write-Host "  ★ SSH 开放，直接 ssh root@$Ip 试" -ForegroundColor Green
    }
    if ($open -contains 80 -or $open -contains 8080 -or $open -contains 8000 -or $open -contains 9999) {
        Write-Host "  ★ 有 Web 管理页，浏览器打开看看有没有调试/工厂模式入口" -ForegroundColor Yellow
        foreach ($p in @(80,8000,8080,9999)) {
            if ($open -contains $p) { Write-Host "      http://${Ip}:$p/" -ForegroundColor White }
        }
    }

    if (-not ($open | Where-Object { $_ -in @(22,23,2323,5555) })) {
        Write-Host ""
        Write-Host "  ✗ 没有可直接登录的端口（22/23/5555 都没开）" -ForegroundColor Yellow
        Write-Host "    原厂固件锁死了，只能走这两条路：" -ForegroundColor Gray
        Write-Host "      1. 买 USB-TTL 接串口（5~15 元，最可靠）" -ForegroundColor White
        Write-Host "      2. U 盘短接强刷第三方固件（刷完自带 adb）" -ForegroundColor White
    }
} else {
    Show-Head "结果"
    Write-Host "  所有端口都关闭（或被防火墙丢弃）。" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  原厂固件只做 IPTV，不开任何管理服务，这是正常的。" -ForegroundColor Gray
    Write-Host "  想拿到 shell 只能：" -ForegroundColor Gray
    Write-Host "    1. USB-TTL 串口（推荐，还能救砖）" -ForegroundColor White
    Write-Host "    2. U 盘短接强刷" -ForegroundColor White
}
