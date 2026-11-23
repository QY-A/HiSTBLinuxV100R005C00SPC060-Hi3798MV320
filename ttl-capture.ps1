# ============================================================
#  ttl-capture.ps1 —— 抓取原始串口数据并做十六进制分析
#
#  用途：ttl-probe 的"可读率"会误判垃圾数据，这个工具不做猜测，
#        直接把原始字节保存下来，输出 hex dump 和数据特征，
#        用来判断"接的是不是真的 UART"。
#
#  用法：
#    .\ttl-capture.ps1                       # 自动选串口，115200，10 秒
#    .\ttl-capture.ps1 -Baud 115200 -Seconds 15
#    .\ttl-capture.ps1 -Port COM3 -Baud 57600
#
#  输出：
#    capture-<波特率>.bin  原始字节（可用 HxD 等工具打开）
#    capture-<波特率>.txt  可读部分
#    屏幕上的 hex dump 和统计
# ============================================================
[CmdletBinding()]
param(
    [string]$Port,
    [int]$Baud = 115200,
    [int]$Seconds = 10,
    [string]$OutDir = '.'
)

$ErrorActionPreference = 'Continue'
function Head($m) {
    Write-Host ""
    Write-Host ("=" * 62) -ForegroundColor DarkCyan
    Write-Host "  $m" -ForegroundColor Cyan
    Write-Host ("=" * 62) -ForegroundColor DarkCyan
}

# ---------- 选串口 ----------
$names = [System.IO.Ports.SerialPort]::GetPortNames()
if (-not $names -or $names.Count -eq 0) {
    Write-Host "没有串口设备。" -ForegroundColor Red
    exit 1
}
if (-not $Port) {
    if ($names.Count -eq 1) { $Port = $names[0] }
    else {
        Write-Host "可用串口：" -ForegroundColor Green
        $names | ForEach-Object { Write-Host "  $_" }
        $sel = Read-Host "输入串口号"
        if ([string]::IsNullOrWhiteSpace($sel)) { exit 0 }
        $Port = $sel.Trim().ToUpper()
    }
}

Head "抓取 $Port @ $Baud，$Seconds 秒"

Write-Host @"
  即将开始。请在这个窗口显示"开始抓取"之后：
    · 如果要抓启动日志 → 给盒子上电
    · 如果只是验证线路 → 不用做任何事

"@ -ForegroundColor Yellow

Write-Host "  3 秒后开始..." -ForegroundColor Red
Start-Sleep -Seconds 3

# ---------- 抓取 ----------
$sp = New-Object System.IO.Ports.SerialPort
$sp.PortName = $Port
$sp.BaudRate = $Baud
$sp.Parity = [System.IO.Ports.Parity]::None
$sp.DataBits = 8
$sp.StopBits = [System.IO.Ports.StopBits]::One
$sp.Handshake = [System.IO.Ports.Handshake]::None
$sp.ReadTimeout = 200
$sp.DtrEnable = $true
$sp.RtsEnable = $true

$buf = New-Object System.Collections.Generic.List[byte]

try {
    $sp.Open()
} catch {
    Write-Host "  打开失败: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

Write-Host "  开始抓取（$Seconds 秒）... " -NoNewline -ForegroundColor Green
$deadline = (Get-Date).AddSeconds($Seconds)
$readBuf = New-Object byte[] 4096

while ((Get-Date) -lt $deadline) {
    try {
        if ($sp.BytesToRead -gt 0) {
            $n = $sp.Read($readBuf, 0, $readBuf.Length)
            for ($i = 0; $i -lt $n; $i++) { $buf.Add($readBuf[$i]) }
        }
    } catch [TimeoutException] {}
    Start-Sleep -Milliseconds 20
}
$sp.Close()
$sp.Dispose()
Write-Host "完成" -ForegroundColor Green

$bytes = $buf.ToArray()
Write-Host ""
Write-Host "  收到 $($bytes.Count) 字节" -ForegroundColor $(if ($bytes.Count -gt 0) { 'Green' } else { 'Yellow' })

if ($bytes.Count -eq 0) {
    Head "无数据"
    Write-Host "  说明：" -ForegroundColor Gray
    Write-Host "    · 线没接对 / TX-RX 接反 / 没共地" -ForegroundColor Gray
    Write-Host "    · 盒子上电太晚，错过了启动日志" -ForegroundColor Gray
    Write-Host "    · 波特率不对（试 -Baud 57600 / 38400）" -ForegroundColor Gray
    exit 0
}

# ---------- 保存 ----------
$binPath = Join-Path $OutDir "capture-$Baud.bin"
$txtPath = Join-Path $OutDir "capture-$Baud.txt"
[System.IO.File]::WriteAllBytes($binPath, $bytes)
$ascii = -join ($bytes | ForEach-Object { if ($_ -ge 32 -and $_ -le 126 -or $_ -eq 10 -or $_ -eq 13) { [char]$_ } else { '.' } })
[System.IO.File]::WriteAllText($txtPath, $ascii, (New-Object System.Text.UTF8Encoding($false)))
Write-Host "  原始数据: $binPath"
Write-Host "  可读视图: $txtPath"

# ---------- 数据特征分析 ----------
Head "数据特征"

$distinct = ($bytes | Sort-Object -Unique).Count
$maxByte = ($bytes | Measure-Object -Maximum).Maximum
$minByte = ($bytes | Measure-Object -Minimum).Minimum
$highCount = ($bytes | Where-Object { $_ -gt 127 }).Count
$nullCount = ($bytes | Where-Object { $_ -eq 0 }).Count
$ffCount   = ($bytes | Where-Object { $_ -eq 255 }).Count
$qCount    = ($bytes | Where-Object { $_ -eq 63 }).Count   # '?'
$spCount   = ($bytes | Where-Object { $_ -eq 32 }).Count   # 空格
$newline   = ($bytes | Where-Object { $_ -eq 10 -or $_ -eq 13 }).Count

Write-Host "  不同字节值    : $distinct  (真实文本通常 40~90；少于 10 说明是固定信号)"
Write-Host "  字节范围      : 0x$('{0:X2}' -f $minByte) ~ 0x$('{0:X2}' -f $maxByte)"
Write-Host "  高位字节(>7F) : $highCount  ($([math]::Round($highCount*100/$bytes.Count,1))%)"
Write-Host "  0x00 字节     : $nullCount  ($([math]::Round($nullCount*100/$bytes.Count,1))%)"
Write-Host "  0xFF 字节     : $ffCount  ($([math]::Round($ffCount*100/$bytes.Count,1))%)"
Write-Host "  '?' (0x3F)    : $qCount  ($([math]::Round($qCount*100/$bytes.Count,1))%)"
Write-Host "  空格 (0x20)   : $spCount  ($([math]::Round($spCount*100/$bytes.Count,1))%)"
Write-Host "  换行 (CR/LF)  : $newline"

# ---------- 关键词检测 ----------
Head "启动日志关键词检测"
$keywords = @('Bootrom','Hiboot','Fastboot','DDR','eMMC','Booting','Linux',
              'U-Boot','UART','boot','Kernel','Loading','NAND','MMC','hi3798','HI3798')
$found = @()
foreach ($kw in $keywords) {
    if ($ascii -match [regex]::Escape($kw)) { $found += $kw }
}
if ($found.Count -gt 0) {
    Write-Host "  ★ 命中关键词: $($found -join ', ')" -ForegroundColor Green
    Write-Host "  → 这是真实的启动日志，波特率正确！" -ForegroundColor Green
} else {
    Write-Host "  ✗ 没有命中任何启动日志关键词" -ForegroundColor Yellow
}

# ---------- Hex Dump ----------
Head "Hex Dump（前 256 字节）"
$show = [Math]::Min(256, $bytes.Count)
for ($i = 0; $i -lt $show; $i += 16) {
    $lineBytes = $bytes[$i..([Math]::Min($i + 15, $show - 1))]
    $hex = ($lineBytes | ForEach-Object { '{0:X2}' -f $_ }) -join ' '
    $asc = -join ($lineBytes | ForEach-Object { if ($_ -ge 32 -and $_ -le 126) { [char]$_ } else { '.' } })
    Write-Host ("  {0:X4}  {1,-48}  {2}" -f $i, $hex, $asc)
}

# ---------- 结论 ----------
Head "结论"

$isText = $false
if ($found.Count -gt 0) { $isText = $true }
elseif ($distinct -gt 40 -and $highCount * 100 / $bytes.Count -lt 10 -and $newline -gt 3) { $isText = $true }

if ($isText) {
    Write-Host "  ✓ 看起来是真实文本数据" -ForegroundColor Green
    Write-Host "    用这个命令看完整日志：" -ForegroundColor White
    Write-Host "      .\serial-monitor.ps1 -Port $Port -Baud $Baud" -ForegroundColor White
}
elseif ($distinct -le 12) {
    Write-Host "  ✗ 数据里只有 $distinct 种不同的字节值 —— 这是固定波形，不是 UART 文本" -ForegroundColor Red
    Write-Host ""
    Write-Host "  最可能的原因：" -ForegroundColor Yellow
    Write-Host "    1. 接的不是 UART TX 引脚（接到了 SPI / I2S / 其他信号）" -ForegroundColor Gray
    Write-Host "    2. 这个 COM 口不是你的 USB-TTL（是别的 USB 设备）" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  验证方法（关键）：" -ForegroundColor Cyan
    Write-Host "    · 把接到盒子上的三根线全部拔掉（USB-TTL 仍插在电脑上）" -ForegroundColor White
    Write-Host "    · 再跑一次本脚本" -ForegroundColor White
    Write-Host "    · 如果还有数据 → 这个 COM 口根本不是 TTL，是别的设备" -ForegroundColor White
    Write-Host "    · 如果没有数据了 → TTL 是对的，但盒子那边接错引脚了" -ForegroundColor White
}
elseif ($highCount * 100 / $bytes.Count -gt 30) {
    Write-Host "  ✗ 大量高位字节（>0x7F）—— 典型的波特率不匹配" -ForegroundColor Red
    Write-Host "    换 -Baud 57600 / 38400 / 9600 再试" -ForegroundColor Gray
}
else {
    Write-Host "  ? 数据看起来不像可读文本，也不像固定波形" -ForegroundColor Yellow
    Write-Host "    不同字节值 $distinct 种，可能是波特率略有偏差" -ForegroundColor Gray
    Write-Host "    先把 capture-$Baud.bin 发出来分析" -ForegroundColor Gray
}
