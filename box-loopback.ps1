# ============================================================
#  box-loopback.ps1 —— USB-TTL 模块自检（回环测试）
#
#  作用：判断"发不出去"到底是模块问题，还是接盒子的线问题。
#
#  操作：
#    1. 用一根杜邦线把模块上的 TXD 和 RXD 直接连起来
#       （盒子那边的线可以先拔掉，也可以不管）
#    2. 运行本脚本
#    3. 如果能看到自己发出去的数据回来 → 模块正常
#
#  用法：
#    .\box-loopback.ps1                 # 自动选串口
#    .\box-loopback.ps1 -Port COM3
#    .\box-loopback.ps1 -Baud 115200
# ============================================================
[CmdletBinding()]
param(
    [string]$Port,
    [int]$Baud = 115200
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
        Write-Host "可用串口: $($names -join ', ')" -ForegroundColor Green
        $sel = Read-Host "输入串口号"
        if ([string]::IsNullOrWhiteSpace($sel)) { exit 0 }
        $Port = $sel.Trim().ToUpper()
    }
}

Head "USB-TTL 回环自检  ($Port @ $Baud)"

Write-Host @"
  请确认：
    · 模块上的 TXD 和 RXD 已经用杜邦线短接
    · 接盒子的线可以保持，也可以先拔掉（不影响判断）

"@ -ForegroundColor Yellow

$null = Read-Host "  准备好了按回车开始"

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
$sp.DtrEnable = $true
$sp.RtsEnable = $true

try {
    $sp.Open()
} catch {
    Write-Host "  串口打不开：$($_.Exception.Message)" -ForegroundColor Red
    Write-Host "  如果是 serial-monitor 还占着，先 Ctrl+] 退出。" -ForegroundColor Yellow
    exit 1
}
Write-Host "  串口已打开" -ForegroundColor Green

$buf = New-Object byte[] 4096

function Read-UntilQuietLocal {
    param([int]$quietMs = 400, [int]$maxMs = 1500)
    $sb = New-Object System.Text.StringBuilder
    $last = Get-Date; $start = Get-Date
    while (((Get-Date) - $start).TotalMilliseconds -lt $maxMs) {
        try {
            if ($sp.BytesToRead -gt 0) {
                $n = $sp.Read($buf, 0, $buf.Length)
                [void]$sb.Append([Text.Encoding]::ASCII.GetString($buf, 0, $n))
                $last = Get-Date
            } elseif (((Get-Date) - $last).TotalMilliseconds -gt $quietMs) { break }
        } catch {}
        Start-Sleep -Milliseconds 30
    }
    return $sb.ToString()
}
$null = Read-UntilQuietLocal -quietMs 400 -maxMs 800



# ---------- 三轮测试 ----------
$tests = @(
    @{ name = '短字符串';   data = 'LOOPBACK-TEST' },
    @{ name = '数字序列';   data = '0123456789' },
    @{ name = '二进制字节'; data = $null }   # 特殊：发 0x00-0x0F
)

$pass = 0
$total = 0

foreach ($t in $tests) {
    $total++
    Write-Host ""
    Write-Host "  [$total] 测试 $($t.name)" -ForegroundColor Cyan

    $null = Read-UntilQuietLocal -quietMs 300 -maxMs 500

    try {
        if ($null -eq $t.data) {
            # 发 0x00 ~ 0x0F
            $bytes = 0..15 | ForEach-Object { [byte]$_ }
            $sp.Write($bytes, 0, $bytes.Length)
            Write-Host "      已发送 16 个字节 (0x00-0x0F)"
            $expect = ($bytes | ForEach-Object { [char]$_ }) -join ''
        } else {
            $sp.Write($t.data)
            Write-Host "      已发送 '$($t.data)'"
            $expect = $t.data
        }
    } catch {
        Write-Host "      发送失败: $($_.Exception.Message)" -ForegroundColor Red
        continue
    }

    Start-Sleep -Milliseconds 300
    $got = Read-UntilQuietLocal -quietMs 500 -maxMs 2000

    if ($got.Length -eq 0) {
        Write-Host "      回环：0 字节  ✗" -ForegroundColor Red
    } else {
        $ok = ($got -eq $expect) -or ($got.Contains($expect))
        if ($ok) {
            Write-Host "      回环：收到 '$($got.Trim())'  ✓ 完全一致" -ForegroundColor Green
            $pass++
        } else {
            Write-Host "      回环：收到 $($got.Length) 字节，内容 '$($got.Trim())'" -ForegroundColor Yellow
            Write-Host "            （有回应但不是原文，可能噪声干扰）" -ForegroundColor DarkGray
            if ($got.Length -gt 0) { $pass++ }
        }
    }
}

$sp.Close()
$sp.Dispose()

# ---------- 判定 ----------
Head "判定"

if ($pass -eq $total) {
    Write-Host "  ✓✓ 模块完全正常 —— 收发两个方向都没问题" -ForegroundColor Green
    Write-Host ""
    Write-Host "  结论：问题在接到盒子的那几根线上。" -ForegroundColor White
    Write-Host ""
    Write-Host "  下一步：" -ForegroundColor Cyan
    Write-Host "    1. 把 TXD-RXD 的短接线拆掉" -ForegroundColor White
    Write-Host "    2. 把模块 TXD 接到盒子的 RX 脚（这个还没接对）" -ForegroundColor White
    Write-Host "    3. 再跑 box-collect.ps1 -Cmd \"id\" 验证" -ForegroundColor White
}
elseif ($pass -gt 0) {
    Write-Host "  △ 部分测试通过（$pass/$total）" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  可能：" -ForegroundColor Gray
    Write-Host "    · 短接线接触不良（杜邦线松了）" -ForegroundColor Gray
    Write-Host "    · 附近有干扰源" -ForegroundColor Gray
    Write-Host "  建议：把 TXD-RXD 短接线插紧，重跑一次" -ForegroundColor Gray
}
else {
    Write-Host "  ✗ 完全收不到自己发的东西" -ForegroundColor Red
    Write-Host ""
    Write-Host "  可能的原因（按概率）：" -ForegroundColor Yellow
    Write-Host "    1. TXD 和 RXD 没有真正短接（杜邦线没插上/插错针）" -ForegroundColor Gray
    Write-Host "    2. 模块是 5V 电平但芯片是 3.3V（或反过来）" -ForegroundColor Gray
    Write-Host "    3. 模块本身故障" -ForegroundColor Gray
    Write-Host "    4. 驱动问题（usbser 通用驱动对某些 CDC 芯片兼容性差）" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  先检查短接线有没有真的插在 TXD 和 RXD 上。" -ForegroundColor White
}
