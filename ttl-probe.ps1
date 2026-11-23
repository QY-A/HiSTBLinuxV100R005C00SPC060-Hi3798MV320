# ============================================================
#  ttl-probe.ps1 —— 自动探测 TTL 串口波特率
#
#  场景：你不知道盒子的 UART 是 115200 还是 57600/38400，
#        也不知道接的焊盘对不对。
#  做法：逐个波特率监听，根据收到的字节和可读字符比例判断。
#
#  用法：
#    .\ttl-probe.ps1                      # 列出串口
#    .\ttl-probe.ps1 -Port COM3            # 开始探测
#    .\ttl-probe.ps1 -Port COM3 -Seconds 8
#
#  操作：脚本会提示你"给盒子上电"，按提示做。
# ============================================================
[CmdletBinding()]
param(
    [string]$Port,
    [int]$Seconds = 6
)

$ErrorActionPreference = 'Continue'
function Head($m) {
    Write-Host ""
    Write-Host ("=" * 58) -ForegroundColor DarkCyan
    Write-Host "  $m" -ForegroundColor Cyan
    Write-Host ("=" * 58) -ForegroundColor DarkCyan
}

# ---------- 列串口 ----------
$names = [System.IO.Ports.SerialPort]::GetPortNames()
Head "可用串口"
if (-not $names -or $names.Count -eq 0) {
    Write-Host "  没有检测到串口。" -ForegroundColor Yellow
    Write-Host "  检查 USB-TTL 是否插好、CH340 驱动是否装了。" -ForegroundColor Gray
    exit 1
}
foreach ($n in $names) {
    $desc = ''
    try {
        $w = Get-CimInstance Win32_PnPEntity -Filter "Caption like '%$n%'" -ErrorAction SilentlyContinue
        if ($w) { $desc = ($w | Select-Object -First 1).Caption }
    } catch {}
    Write-Host ("  {0,-8} {1}" -f $n, $desc) -ForegroundColor Green
}

if (-not $Port) {
    if ($names.Count -eq 1) {
        $Port = $names[0]
        Write-Host ""
        Write-Host "  只有一个串口，自动使用 $Port" -ForegroundColor Green
    } else {
        Write-Host ""
        $sel = Read-Host "  输入要探测的串口号（如 COM3，直接回车取消）"
        if ([string]::IsNullOrWhiteSpace($sel)) { exit 0 }
        $Port = $sel.Trim().ToUpper()
    }
}

# ---------- 探测 ----------
Head "探测 $Port"

Write-Host @"
  即将按顺序测试这些波特率：115200 → 57600 → 38400 → 9600 → 230400
  每个测 $Seconds 秒。

  ★ 请在看到 "开始监听" 后立刻给盒子上电（或按遥控开机）
    —— 启动日志只在上电后几十秒内输出，错过要重来。

"@ -ForegroundColor Yellow

Write-Host "  3 秒后自动开始监听 —— 请现在给盒子上电！" -ForegroundColor Red
for ($i = 3; $i -ge 1; $i--) {
    Write-Host ("    " + $i + " ...") -ForegroundColor Yellow
    Start-Sleep -Seconds 1
}
Write-Host "    开始！" -ForegroundColor Red
Write-Host ""

$bauds = @(115200, 57600, 38400, 9600, 230400)
$results = @()

foreach ($baud in $bauds) {
    Write-Host ""
    Write-Host "  ── 测试 $baud ──" -ForegroundColor Cyan
    Write-Host "     开始监听 $Seconds 秒 ... " -NoNewline

    $sp = New-Object System.IO.Ports.SerialPort
    $sp.PortName = $Port
    $sp.BaudRate = $baud
    $sp.Parity = [System.IO.Ports.Parity]::None
    $sp.DataBits = 8
    $sp.StopBits = [System.IO.Ports.StopBits]::One
    $sp.Handshake = [System.IO.Ports.Handshake]::None
    $sp.ReadTimeout = 200
    $sp.DtrEnable = $true
    $sp.RtsEnable = $true

    $total = 0
    $printable = 0
    $readBuf = New-Object byte[] 4096
    $sample = New-Object System.Text.StringBuilder

    try {
        $sp.Open()
        $deadline = (Get-Date).AddSeconds($Seconds)
        while ((Get-Date) -lt $deadline) {
            try {
                if ($sp.BytesToRead -gt 0) {
                    # 关键：用 Read 读原始字节，绝不用 ReadExisting（它会用 ASCII 解码，>127 变 '?'）
                    $n = $sp.Read($readBuf, 0, $readBuf.Length)
                    for ($bi = 0; $bi -lt $n; $bi++) {
                        $b = $readBuf[$bi]
                        $total++
                        if (($b -ge 32 -and $b -le 126) -or $b -eq 10 -or $b -eq 13) { $printable++ }
                        if ($sample.Length -lt 400) { [void]$sample.Append([char]$b) }
                    }
                }
            } catch [TimeoutException] {}
            Start-Sleep -Milliseconds 30
        }
        $sp.Close()
    } catch {
        Write-Host "打开失败: $($_.Exception.Message)" -ForegroundColor Red
        continue
    } finally {
        try { $sp.Dispose() } catch {}
    }

    $ratio = if ($total -gt 0) { [math]::Round($printable * 100.0 / $total, 1) } else { 0 }
    $verdict = ''
    if ($total -eq 0) {
        $verdict = '无数据'
        Write-Host $verdict -ForegroundColor DarkGray
    } elseif ($ratio -ge 85) {
        $verdict = "★ 很可能是正确波特率（可读率 $ratio%）"
        Write-Host $verdict -ForegroundColor Green
    } elseif ($ratio -ge 50) {
        $verdict = "部分可读（$ratio%），可能是波特率接近但不完全对"
        Write-Host $verdict -ForegroundColor Yellow
    } else {
        $verdict = "乱码（可读率 $ratio%）—— 波特率不对"
        Write-Host $verdict -ForegroundColor Red
    }

    $clean = ($sample.ToString() -replace '[^\x20-\x7E\r\n]', '.')
    if ($clean.Trim()) {
        $preview = ($clean -split "`n" | Where-Object { $_.Trim() } | Select-Object -First 3) -join ' | '
        Write-Host "     样本: $($preview.Substring(0,[Math]::Min(150,$preview.Length)))" -ForegroundColor DarkGray
    }

    $results += [pscustomobject]@{
        Baud = $baud; Bytes = $total; Readable = $ratio; Verdict = $verdict
    }
}

# ---------- 汇总 ----------
Head "结果汇总"
$results | Format-Table -AutoSize

$best = $results | Where-Object { $_.Bytes -gt 0 } | Sort-Object Readable -Descending | Select-Object -First 1
if ($best -and $best.Readable -ge 50) {
    Write-Host ""
    Write-Host "  ✓ 用这个参数打开完整监视器：" -ForegroundColor Green
    Write-Host "      .\serial-monitor.ps1 -Port $Port -Baud $($best.Baud) -LogFile box.log" -ForegroundColor White
} elseif ($results | Where-Object { $_.Bytes -gt 0 }) {
    Write-Host ""
    Write-Host "  收到数据但都不可读 —— 可能：" -ForegroundColor Yellow
    Write-Host "    · 接的不是 UART 脚（接到了其他信号）" -ForegroundColor Gray
    Write-Host "    · TX/RX 需要加强上拉" -ForegroundColor Gray
    Write-Host "    · 波特率是个非标值" -ForegroundColor Gray
} else {
    Write-Host ""
    Write-Host "  所有波特率都没收到数据 —— 可能：" -ForegroundColor Yellow
    Write-Host "    · 接错焊盘了（换个候选点）" -ForegroundColor Gray
    Write-Host "    · TX/RX 接反了（对调再试）" -ForegroundColor Gray
    Write-Host "    · 没共地（GND 一定要接）" -ForegroundColor Gray
    Write-Host "    · 盒子上电太慢，错过了日志（重跑，上电要快）" -ForegroundColor Gray
}
