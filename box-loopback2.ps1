# ============================================================
#  box-loopback2.ps1 —— 严格的回环测试（带干扰检测）
#
#  跟第一版的区别：
#    1. 先检测"是否还连着盒子"（有数据流就提示拔线）
#    2. 回环期间如果收到的是盒子日志，会明确指出，不算通过
#    3. 多次重试，排除偶发
#
#  正确操作：
#    · 拔掉所有接到盒子的杜邦线（GND/RXD/TXD 全拔）
#    · 只留 USB-TTL 插在电脑上
#    · 用一根杜邦线把模块的 TXD 和 RXD 短接
#    · 运行本脚本
# ============================================================
[CmdletBinding()]
param(
    [string]$Port,
    [int]$Baud = 115200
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

Head "严格回环测试  $Port @ $Baud"

Write-Host @"
  【操作要求】

  1. 把接到盒子上的杜邦线【全部拔掉】（GND、RXD、TXD 三根都拔）
     —— 只留 USB-TTL 插在电脑的 USB 口上

  2. 用一根杜邦线，把模块的【TXD】和【RXD】两个针直接连起来

  3. 确认插紧，两个针都插到底

"@ -ForegroundColor Yellow

$null = Read-Host "  完成后按回车开始"

# ---------- 打开端口 ----------
$sp = New-Object System.IO.Ports.SerialPort
$sp.PortName = $Port
$sp.BaudRate = $Baud
$sp.Parity = [System.IO.Ports.Parity]::None
$sp.DataBits = 8
$sp.StopBits = [System.IO.Ports.StopBits]::One
$sp.Handshake = [System.IO.Ports.Handshake]::None
$sp.ReadTimeout = 300
$sp.WriteTimeout = 500
$sp.DtrEnable = $false
$sp.RtsEnable = $false

try { $sp.Open() } catch { Write-Host "  打不开: $($_.Exception.Message)" -ForegroundColor Red; exit 1 }
Write-Host "  串口已打开" -ForegroundColor Green

$buf = New-Object byte[] 4096

function ReadFor {
    param([int]$Ms = 1500, [int]$QuietMs = 400)
    $sb = New-Object System.Text.StringBuilder
    $start = Get-Date; $last = Get-Date
    while (((Get-Date) - $start).TotalMilliseconds -lt $Ms) {
        try {
            if ($sp.BytesToRead -gt 0) {
                $n = $sp.Read($buf, 0, $buf.Length)
                [void]$sb.Append([Text.Encoding]::UTF8.GetString($buf, 0, $n))
                $last = Get-Date
            } elseif (((Get-Date) - $last).TotalMilliseconds -gt $QuietMs) { break }
        } catch {}
        Start-Sleep -Milliseconds 30
    }
    return $sb.ToString()
}

# ---------- 阶段 1：干扰检测 ----------
Head "阶段 1：检测是否还连着盒子"

Write-Host "  静默观察 3 秒 ..." -NoNewline
$idle = ReadFor -Ms 3000 -QuietMs 1500
Write-Host " 收到 $($idle.Length) 字符"

$contaminated = $false
if ($idle.Length -gt 0) {
    $contaminated = $true
    Write-Host ""
    Write-Host "  ⚠ 检测到数据流 —— 说明还有线连着盒子（或盒子在输出日志）" -ForegroundColor Red
    Write-Host "  内容片段：" -ForegroundColor DarkYellow
    ($idle -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 3) | ForEach-Object {
        Write-Host "      | $(($_.Trim()).Substring(0,[Math]::Min(100,$_.Trim().Length)))" -ForegroundColor DarkGray
    }
    Write-Host ""
    Write-Host "  → 请把接盒子的线全部拔掉，然后重新运行本脚本" -ForegroundColor Yellow
    Write-Host "  → 继续测试也可以，但结果不可信" -ForegroundColor Yellow
    Write-Host ""
    $go = Read-Host "  仍然继续测试？(y/N)"
    if ($go -ne 'y') { $sp.Close(); $sp.Dispose(); exit 0 }
} else {
    Write-Host "  ✓ 线路安静（没有接盒子）" -ForegroundColor Green
}

# ---------- 阶段 2：回环测试（多轮）----------
Head "阶段 2：回环测试（5 轮）"

$passCount = 0
$noiseCount = 0

for ($round = 1; $round -le 5; $round++) {
    # 用带时间戳的唯一字符串，避免和日志内容撞车
    $marker = "LB$round-" + (Get-Random -Minimum 10000 -Maximum 99999)
    Write-Host ("  第 {0} 轮  发送 '{1}' : " -f $round, $marker) -NoNewline

    # 清空
    try { $null = $sp.ReadExisting() } catch {}

    try {
        $bytes = [Text.Encoding]::ASCII.GetBytes($marker)
        $sp.Write($bytes, 0, $bytes.Length)
    } catch {
        Write-Host "发送异常 $($_.Exception.Message)" -ForegroundColor Red
        continue
    }

    Start-Sleep -Milliseconds 250
    $resp = ReadFor -Ms 1200 -QuietMs 350

    if ($resp.Length -eq 0) {
        Write-Host "0 字节" -ForegroundColor Red
    }
    elseif ($resp.Contains($marker)) {
        Write-Host "✓ 收回自己的标记 '$marker'" -ForegroundColor Green
        $passCount++
    }
    else {
        # 收到了东西但不是我们的标记
        $noiseCount++
        $preview = ($resp -replace '[^\x20-\x7E]', '.').Trim()
        $preview = $preview.Substring(0, [Math]::Min(70, $preview.Length))
        Write-Host "收到 $($resp.Length) 字节但非标记: '$preview'" -ForegroundColor Yellow
    }
}

$sp.Close()
$sp.Dispose()

# ---------- 判定 ----------
Head "判定"

Write-Host "  通过轮数: $passCount / 5"
Write-Host "  噪声轮数: $noiseCount / 5"
Write-Host ""

if ($passCount -ge 4) {
    Write-Host "  ✓✓✓ 模块完全正常！TXD → RXD 回环成功" -ForegroundColor Green
    Write-Host ""
    Write-Host "  结论：模块收发双向都好。" -ForegroundColor White
    Write-Host "  问题在接到盒子的线上 —— 特别是 TXD 接盒子 RX 那根。" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  下一步：" -ForegroundColor Cyan
    Write-Host "    1. 拆掉 TXD-RXD 短接线" -ForegroundColor White
    Write-Host "    2. 恢复：模块 GND→盒子GND，模块RXD→盒子TX（这两根已验证可用）" -ForegroundColor White
    Write-Host "    3. 模块 TXD → 盒子 RX（这根要接对）" -ForegroundColor White
    Write-Host "    4. 跑 box-collect.ps1 -Cmd \"id\" 验证" -ForegroundColor White
}
elseif ($passCount -ge 1) {
    Write-Host "  △ 只有 $passCount 轮通过 —— 接触不良" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  杜邦线可能没插紧。把 TXD-RXD 的短接线重新插一遍，重跑。" -ForegroundColor Gray
}
elseif ($noiseCount -gt 0) {
    Write-Host "  ✗ 收到数据但不是自己的标记" -ForegroundColor Red
    Write-Host ""
    Write-Host "  说明有别的信号串进来了（盒子日志、干扰）。" -ForegroundColor Yellow
    if ($contaminated) {
        Write-Host "  最可能：接盒子的线还没拔干净。" -ForegroundColor White
        Write-Host "  请确认 GND / RXD / TXD 三根线都从模块上拔下来了。" -ForegroundColor White
    }
    else {
        Write-Host "  可能短接线旁边有干扰源，或者模块 RX 灵敏度异常。" -ForegroundColor Gray
    }
}
else {
    Write-Host "  ✗✗ 五轮全部 0 字节" -ForegroundColor Red
    Write-Host ""
    Write-Host "  线路安静（阶段 1 已确认），短接后仍然收不到 ——" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  ┌─────────────────────────────────────────────────────┐" -ForegroundColor Red
    Write-Host "  │  模块的 TX 通道不工作                                │" -ForegroundColor Red
    Write-Host "  │                                                       │" -ForegroundColor Red
    Write-Host "  │  原因：usbser 通用驱动 + 非标准 CDC 芯片，写入静默失败 │" -ForegroundColor Red
    Write-Host "  │                                                       │" -ForegroundColor Red
    Write-Host "  │  解决：换 CH340G 模块（认准 VID_1A86 PID_7523）      │" -ForegroundColor Red
    Write-Host "  └─────────────────────────────────────────────────────┘" -ForegroundColor Red
    Write-Host ""
    Write-Host "  这块模块的 RX 是好的（能收盒子日志），TX 是废的。" -ForegroundColor Gray
    Write-Host "  继续在它身上花时间不会有结果 —— 换模块是最快的路。" -ForegroundColor White
}
