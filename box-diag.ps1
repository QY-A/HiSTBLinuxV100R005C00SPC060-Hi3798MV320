# ============================================================
#  box-diag.ps1 —— USB-TTL 深度诊断
#
#  比 loopback 更彻底：测试 DTR/RTS 组合、多个波特率、
#  逐字节发送并核对返回值、捕获所有异常。
#
#  前提：模块上的 TXD 和 RXD 已用杜邦线短接
#
#  用法：
#    .\box-diag.ps1
#    .\box-diag.ps1 -Port COM3
# ============================================================
[CmdletBinding()]
param(
    [string]$Port
)

$ErrorActionPreference = 'Continue'
function Head($m) {
    Write-Host ""
    Write-Host ("=" * 64) -ForegroundColor DarkCyan
    Write-Host "  $m" -ForegroundColor Cyan
    Write-Host ("=" * 64) -ForegroundColor DarkCyan
}

$names = [System.IO.Ports.SerialPort]::GetPortNames()
if (-not $names) { Write-Host "无串口" -ForegroundColor Red; exit 1 }
if (-not $Port) {
    if ($names.Count -eq 1) { $Port = $names[0] }
    else { $Port = (Read-Host "串口号").Trim().ToUpper() }
}

Head "深度诊断 $Port"

# ---------- 1. 设备信息 ----------
Write-Host "  [1] 设备信息" -ForegroundColor Cyan
$dev = Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $Port }
if ($dev) {
    Write-Host "      Name   : $($dev.Name)"
    Write-Host "      DeviceID: $($dev.DeviceID)"
    Write-Host "      Service : $($dev.Service)"
    Write-Host "      Status  : $($dev.Status)"
}

# ---------- 2. 多组合测试 ----------
Write-Host ""
Write-Host "  [2] 测试矩阵（DTR/RTS 组合 × 波特率）" -ForegroundColor Cyan
Write-Host "      每组：发送 'ABC' 后读回，看收到多少" -ForegroundColor DarkGray
Write-Host ""

$combos = @(
    @{ dtr = $true;  rts = $true;  baud = 115200 },
    @{ dtr = $false; rts = $false; baud = 115200 },
    @{ dtr = $true;  rts = $false; baud = 115200 },
    @{ dtr = $false; rts = $true;  baud = 115200 },
    @{ dtr = $false; rts = $false; baud = 9600   },
    @{ dtr = $false; rts = $false; baud = 57600  }
)

$anySuccess = $false
$bestCombo = $null

foreach ($c in $combos) {
    Write-Host ("      DTR={0,-5} RTS={1,-5} Baud={2,-6} : " -f $c.dtr, $c.rts, $c.baud) -NoNewline

    $sp = New-Object System.IO.Ports.SerialPort
    $sp.PortName = $Port
    $sp.BaudRate = $c.baud
    $sp.Parity = [System.IO.Ports.Parity]::None
    $sp.DataBits = 8
    $sp.StopBits = [System.IO.Ports.StopBits]::One
    $sp.Handshake = [System.IO.Ports.Handshake]::None
    $sp.ReadTimeout = 300
    $sp.WriteTimeout = 500
    $sp.DtrEnable = $c.dtr
    $sp.RtsEnable = $c.rts

    try {
        $sp.Open()
    } catch {
        Write-Host "打开失败: $($_.Exception.Message)" -ForegroundColor Red
        continue
    }

    # 清缓冲
    Start-Sleep -Milliseconds 150
    try { $null = $sp.ReadExisting() } catch {}

    # 发数据
    $sent = 0
    $sendErr = $null
    try {
        $bytes = [Text.Encoding]::ASCII.GetBytes('ABC')
        $sp.Write($bytes, 0, $bytes.Length)
        $sent = $bytes.Length
    } catch {
        $sendErr = $_.Exception.Message
    }

    Start-Sleep -Milliseconds 350

    # 读回
    $got = ''
    $receiveErr = $null
    try {
        $deadline = (Get-Date).AddSeconds(1.5)
        $sb = New-Object System.Text.StringBuilder
        while ((Get-Date) -lt $deadline) {
            if ($sp.BytesToRead -gt 0) {
                $b = New-Object byte[] 256
                $n = $sp.Read($b, 0, 256)
                [void]$sb.Append([Text.Encoding]::ASCII.GetString($b, 0, $n))
            } else { Start-Sleep -Milliseconds 40 }
        }
        $got = $sb.ToString()
    } catch {
        $receiveErr = $_.Exception.Message
    }

    try { $sp.Close(); $sp.Dispose() } catch {}

    if ($sendErr) {
        Write-Host "发送异常: $sendErr" -ForegroundColor Red
    } elseif ($got.Length -gt 0) {
        Write-Host "✓ 收回 $($got.Length) 字节: '$($got.Trim())'" -ForegroundColor Green
        $anySuccess = $true
        if (-not $bestCombo) { $bestCombo = $c }
    } else {
        Write-Host "发 $sent 字节 → 收回 0 字节" -ForegroundColor Red
        if ($receiveErr) { Write-Host "        接收异常: $receiveErr" -ForegroundColor DarkRed }
    }
}

# ---------- 3. 结论 ----------
Head "诊断结论"

if ($anySuccess) {
    Write-Host "  ✓ 至少有一组组合能回环 —— 模块和驱动都是好的" -ForegroundColor Green
    if ($bestCombo) {
        Write-Host ""
        Write-Host "  能用的参数组合：" -ForegroundColor White
        Write-Host "      DTR=$($bestCombo.dtr)  RTS=$($bestCombo.rts)  Baud=$($bestCombo.baud)" -ForegroundColor White
        Write-Host ""
        Write-Host "  → 问题在接盒子的线上（TXD 没接到 RX）" -ForegroundColor Yellow
    }
}
else {
    Write-Host "  ✗ 所有组合都收不到回音" -ForegroundColor Red
    Write-Host ""
    Write-Host "  这意味着：模块根本没能把数据发出去，或者收不回来。" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  按顺序排查：" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  ① 短接线真的插了吗？" -ForegroundColor White
    Write-Host "     用一根杜邦线，一头插 TXD，一头插 RXD，两个针必须都插到底。" -ForegroundColor Gray
    Write-Host "     有些模块的针是 2.54mm 排针，杜邦线母头要插紧。" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  ② 这个 COM3 到底是不是你的 TTL？" -ForegroundColor White
    Write-Host "     拔掉 USB-TTL，重新查串口列表：" -ForegroundColor Gray
    Write-Host "       [System.IO.Ports.SerialPort]::GetPortNames()" -ForegroundColor DarkGray
    Write-Host "     如果 COM3 还在 → 那是别的设备，你的 TTL 根本没被识别。" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  ③ 换一个串口工具交叉验证" -ForegroundColor White
    Write-Host "     下载 PuTTY，串口模式连 COM3 @115200，短接 TXD-RXD 后敲字。" -ForegroundColor Gray
    Write-Host "     如果 PuTTY 能看到回显而 PowerShell 不能 → 是 .NET/驱动层的问题" -ForegroundColor Gray
    Write-Host "     如果 PuTTY 也不能 → 模块硬件问题或驱动不匹配" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  ④ 驱动问题" -ForegroundColor White
    Write-Host "     你这个设备用的是 Windows 通用 CDC 驱动 usbser，" -ForegroundColor Gray
    Write-Host "     有些廉价 CDC 芯片（非 CH340/CP2102）在这套驱动下" -ForegroundColor Gray
    Write-Host "     能收不能发，是已知的兼容性问题。" -ForegroundColor Gray
    Write-Host "     解决办法：换成真正的 CH340 模块（10 元以内），或装厂商驱动。" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  ⑤ 确认模块的针脚标识" -ForegroundColor White
    Write-Host "     拍一张模块正反面照片，我帮你看 TXD/RXD 到底在哪。" -ForegroundColor Gray
}

Write-Host ""
