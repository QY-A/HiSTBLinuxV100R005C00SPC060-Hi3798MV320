# ============================================================
#  box-talk.ps1 —— 精确验证串口输入/输出（不靠回环，直接对话）
#
#  原理：不再用"回环"猜测。直接给盒子发命令，看它回什么。
#        用唯一标记字符串，避免和盒子日志混淆。
#
#  用法：
#    .\box-talk.ps1                 # 自动选串口
#    .\box-talk.ps1 -Port COM3
#
#  会依次测：
#    1. 发单个 CR，看提示符是否重新出现
#    2. 发 echo MARKER，看是否回显 MARKER
#    3. 发 id，看身份
#    4. 发 uname -a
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
if (-not $names) { Write-Host "无串口（USB-TTL 没插？）" -ForegroundColor Red; exit 1 }
if (-not $Port) {
    if ($names.Count -eq 1) { $Port = $names[0] }
    else { $Port = (Read-Host "串口号").Trim().ToUpper() }
}

Head "与盒子对话  $Port @ $Baud"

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

try { $sp.Open() } catch { Write-Host "打不开: $($_.Exception.Message)" -ForegroundColor Red; exit 1 }
Write-Host "  串口已打开" -ForegroundColor Green

$buf = New-Object byte[] 8192

function ReadWindow {
    param([int]$Ms = 2500, [int]$QuietMs = 600)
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

function Send {
    param([string]$Text)
    $b = [Text.Encoding]::ASCII.GetBytes($Text)
    $sp.Write($b, 0, $b.Length)
    $sp.BaseStream.Flush()
}

# 先清空
$null = ReadWindow -Ms 1200 -QuietMs 500

# ---------- 测试 1：单 CR ----------
Head "测试 1：发一个回车，看提示符是否重印"

$before = (ReadWindow -Ms 300 -QuietMs 150).Length
Write-Host "  发送 CR (0x0D) ..." -NoNewline
Send "`r`n"
Start-Sleep -Milliseconds 400
$r1 = ReadWindow -Ms 2500 -QuietMs 600
Write-Host "  收到 $($r1.Length) 字符"

$hasPrompt = $r1 -match 'console:.*[#$]'
if ($hasPrompt) {
    Write-Host "  ✓✓ 提示符重新出现 —— 输入通道确认可用！" -ForegroundColor Green
} elseif ($r1.Length -gt 0) {
    Write-Host "  收到了数据但没看到提示符（可能被日志淹了）" -ForegroundColor Yellow
} else {
    Write-Host "  ✗ 无响应" -ForegroundColor Red
}

# ---------- 测试 2：三种行结束符轮试 ----------
Head "测试 2：echo 标记（测 CR / LF / CRLF 三种行结束符）"

$marker = "DSHMARK" + (Get-Random -Minimum 1000 -Maximum 9999)
$terminators = @(
    @{ name = 'CR   (0x0D)';   seq = "`r" },
    @{ name = 'LF   (0x0A)';   seq = "`n" },
    @{ name = 'CRLF (0x0D0A)'; seq = "`r`n" }
)

$echoOk = $false
$goodTerm = $null

foreach ($term in $terminators) {
    Write-Host ""
    Write-Host "  ── 用 $($term.name) ──" -ForegroundColor Cyan
    $null = ReadWindow -Ms 400 -QuietMs 250

    Write-Host "     发送: echo $marker" -NoNewline
    Send "echo $marker"
    Send $term.seq
    Start-Sleep -Milliseconds 600
    $rr = ReadWindow -Ms 3000 -QuietMs 700
    Write-Host "    收到 $($rr.Length) 字符"

    if ($rr -match [regex]::Escape($marker)) {
        Write-Host "    ✓✓✓ 命中标记！行结束符 = $($term.name)" -ForegroundColor Green
        $echoOk = $true
        $goodTerm = $term.name
        $r2 = $rr
        break
    } else {
        $clean = ($rr -replace '[^\x20-\x7E\r\n]', '.')
        $preview = ($clean -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 2) -join ' / '
        if ($preview) {
            Write-Host "    未命中，收到: $(if($preview.Length -gt 90){$preview.Substring(0,90)+'...'}else{$preview})" -ForegroundColor DarkGray
        } else {
            Write-Host "    无任何输出" -ForegroundColor DarkGray
        }
        $r2 = $rr
    }
}

if (-not $echoOk) {
    Write-Host ""
    Write-Host "  ✗ 三种行结束符都没能触发 echo 回显" -ForegroundColor Red
}

# ---------- 测试 3：id ----------
Head "测试 3：执行 id"

Send "`r`n"
Start-Sleep -Milliseconds 300
$null = ReadWindow -Ms 600 -QuietMs 300
Write-Host "  发送: id" -NoNewline
Send "id`r`n"
Start-Sleep -Milliseconds 600
$r3 = ReadWindow -Ms 3500 -QuietMs 800
Write-Host "  收到 $($r3.Length) 字符"

$idMatch = $r3 -match 'uid=\d+'
if ($idMatch) {
    Write-Host "  ✓✓✓ 拿到身份信息！" -ForegroundColor Green
    $m = [regex]::Match($r3, 'uid=\d+\([^)]*\)[^\r\n]*')
    if ($m.Success) { Write-Host "      $($m.Value)" -ForegroundColor Green }
} else {
    Write-Host "  ✗ 没看到 uid=" -ForegroundColor Red
    $clean = ($r3 -replace '[^\x20-\x7E\r\n]', '.')
    ($clean -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 6) | ForEach-Object {
        Write-Host "      | $(($_.Trim()).Substring(0,[Math]::Min(110,$_.Trim().Length)))" -ForegroundColor DarkGray
    }
}

# ---------- 测试 4：uname ----------
Head "测试 4：执行 uname -a"

Write-Host "  发送: uname -a" -NoNewline
Send "uname -a`r`n"
Start-Sleep -Milliseconds 600
$r4 = ReadWindow -Ms 3000 -QuietMs 700
Write-Host "  收到 $($r4.Length) 字符"

if ($r4 -match 'Linux') {
    Write-Host "  ✓ 拿到内核信息" -ForegroundColor Green
    $m = [regex]::Match($r4, 'Linux\s+\S+[^\r\n]*')
    if ($m.Success) { Write-Host "      $($m.Value)" -ForegroundColor Green }
} else {
    Write-Host "  ✗ 没看到 Linux 字样" -ForegroundColor Red
}

$sp.Close()
$sp.Dispose()

# ---------- 汇总 ----------
Head "汇总"

$score = 0
if ($hasPrompt) { $score++ }
if ($echoOk) { $score++ }
if ($idMatch) { $score++ }
if ($r4 -match 'Linux') { $score++ }

Write-Host "  通过项: $score / 4"
Write-Host ""

if ($score -ge 3) {
    Write-Host "  ✓✓✓ 串口双向完全正常！" -ForegroundColor Green
    Write-Host "  之前 box-collect 失败是脚本过滤逻辑的问题，不是线路问题。" -ForegroundColor White
    Write-Host ""
    Write-Host "  下一步：直接采集全部信息" -ForegroundColor Cyan
    Write-Host "      .\box-collect.ps1" -ForegroundColor White
}
elseif ($score -ge 1) {
    Write-Host "  △ 部分成功（$score/4）—— 通信不稳定" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  可能：波特率有偏差 / 线接触不良 / 干扰" -ForegroundColor Gray
    Write-Host "  试：-Baud 57600 或 -Baud 38400" -ForegroundColor Gray
}
else {
    Write-Host "  ✗ 四项全失败" -ForegroundColor Red
    Write-Host "  检查：盒子是否通电 / TXD 是否接到盒子 RX / GND 是否共地" -ForegroundColor Gray
}
