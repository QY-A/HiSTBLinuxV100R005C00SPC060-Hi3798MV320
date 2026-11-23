# ============================================================
#  box-collect.ps1 —— 自动通过 TTL 串口采集盒子信息
#
#  不需要手动敲命令。自动打开串口、逐条执行、保存结果。
#
#  用法：
#    .\box-collect.ps1                      # 用默认列表采集
#    .\box-collect.ps1 -Cmd "id"            # 只执行一条
#    .\box-collect.ps1 -Port COM3
#    .\box-collect.ps1 -Quiet 1500          # 每条命令等待静默时间(ms)
#
#  前提：serial-monitor.ps1 已关闭（串口不能被占用）
# ============================================================
[CmdletBinding()]
param(
    [string]$Port,
    [string]$Cmd,
    [int]$Quiet = 1200,
    [string]$OutDir = '.'
)

$ErrorActionPreference = 'Continue'
function Head($m) {
    Write-Host ""
    Write-Host ("=" * 64) -ForegroundColor DarkCyan
    Write-Host "  $m" -ForegroundColor Cyan
    Write-Host ("=" * 64) -ForegroundColor DarkCyan
}

# ---------- 选串口 ----------
$names = [System.IO.Ports.SerialPort]::GetPortNames()
if (-not $names -or $names.Count -eq 0) {
    Write-Host "没有串口设备。检查 USB-TTL 是否插好。" -ForegroundColor Red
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

# ---------- 命令列表 ----------
if ($Cmd) {
    $commands = @($Cmd)
} else {
    $commands = @(
        @{c='id';                                  t='当前身份'},
        @{c='uname -a';                            t='内核版本'},
        @{c='cat /proc/cmdline';                   t='启动参数'},
        @{c='cat /proc/partitions';                t='分区表(proc)'},
        @{c='ls -l /dev/block/by-name/';           t='分区表(by-name)'},
        @{c='df -h';                               t='存储使用'},
        @{c='free -m';                             t='内存'},
        @{c='ls /sys/class/net/';                  t='网络接口'},
        @{c='getprop ro.product.model';            t='机型'},
        @{c='getprop ro.build.version.release';    t='Android 版本'},
        @{c='getprop ro.product.cpu.abilist';      t='CPU ABI'},
        @{c='getprop | grep -i -E "wlan|wifi"';    t='WiFi 属性'},
        @{c='ls /vendor/firmware/ 2>/dev/null | head -15'; t='vendor 固件'},
        @{c='su -c id';                            t='尝试提权'}
    )
}

Head "串口 $Port  ·  共 $($commands.Count) 条命令"

# ---------- 打开端口 ----------
$sp = New-Object System.IO.Ports.SerialPort
$sp.PortName = $Port
$sp.BaudRate = 115200
$sp.Parity = [System.IO.Ports.Parity]::None
$sp.DataBits = 8
$sp.StopBits = [System.IO.Ports.StopBits]::One
$sp.Handshake = [System.IO.Ports.Handshake]::None
$sp.ReadTimeout = 200
$sp.DtrEnable = $true
$sp.RtsEnable = $true

try {
    $sp.Open()
} catch {
    Write-Host "  串口打不开: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "  如果是 serial-monitor 还开着，先按 Ctrl+] 退出它。" -ForegroundColor Yellow
    exit 1
}
Write-Host "  串口已打开" -ForegroundColor Green

$readBuf = New-Object byte[] 8192

function Read-UntilQuiet {
    param([int]$QuietMs, [int]$MaxMs = 6000)
    $sb = New-Object System.Text.StringBuilder
    $lastData = Get-Date
    $start = Get-Date
    while ($true) {
        if (((Get-Date) - $start).TotalMilliseconds -gt $MaxMs) { break }
        try {
            if ($sp.BytesToRead -gt 0) {
                $n = $sp.Read($readBuf, 0, $readBuf.Length)
                [void]$sb.Append([Text.Encoding]::UTF8.GetString($readBuf, 0, $n))
                $lastData = Get-Date
            } else {
                if (((Get-Date) - $lastData).TotalMilliseconds -gt $QuietMs) { break }
            }
        } catch [TimeoutException] {}
        Start-Sleep -Milliseconds 40
    }
    return $sb.ToString()
}

# 先清掉缓冲里残留的日志
Write-Host "  清空接收缓冲 ..." -NoNewline
$null = Read-UntilQuiet -QuietMs 600 -MaxMs 1500
Write-Host " ok"
Write-Host ""

# ---------- 逐条执行 ----------
$results = New-Object System.Collections.Generic.List[object]
$idx = 0

foreach ($item in $commands) {
    $idx++
    if ($item -is [hashtable]) { $c = $item.c; $label = $item.t }
    else { $c = $item; $label = '' }

    Write-Host ("  [{0,2}/{1}] {2}" -f $idx, $commands.Count, $c) -NoNewline
    if ($label) { Write-Host "   ($label)" -NoNewline }
    Write-Host ""

    # 发命令（UART console 用 \r 作为行结束）
    try {
        $sp.Write("$c`r")
    } catch {
        Write-Host "        发送失败: $($_.Exception.Message)" -ForegroundColor Red
        continue
    }

    Start-Sleep -Milliseconds 250
    $resp = Read-UntilQuiet -QuietMs $Quiet -MaxMs 6000

    # 去掉回显的命令行本身和提示符噪音
    $clean = $resp
    $clean = $clean -replace "`e\[[0-9;]*[A-Za-z]", ''        # ANSI
    $lines = $clean -split "`r?`n"
    $outLines = @()
    foreach ($ln in $lines) {
        $t = $ln.TrimEnd()
        if ([string]::IsNullOrWhiteSpace($t)) { continue }
        # 跳过命令回显
        if ($t.Trim() -eq $c.Trim()) { continue }
        # 跳过纯提示符行
        if ($t -match '^console:[/\S]*\s*[#$]\s*$') { continue }
        $outLines += $t
    }

    if ($outLines.Count -gt 0) {
        foreach ($ol in ($outLines | Select-Object -First 25)) {
            Write-Host "        $ol" -ForegroundColor Gray
        }
        if ($outLines.Count -gt 25) {
            Write-Host "        ... 还有 $($outLines.Count - 25) 行（见文件）" -ForegroundColor DarkGray
        }
    } else {
        Write-Host "        （无输出）" -ForegroundColor DarkGray
    }

    $results.Add([pscustomobject]@{
        Command = $c
        Label   = $label
        Output  = ($outLines -join "`n")
        Raw     = $resp
    })
    Write-Host ""
}

$sp.Close()
$sp.Dispose()

# ---------- 保存 ----------
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$txtOut = Join-Path $OutDir "box-info-$stamp.txt"
$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine("TBx1-2e 信息采集  $(Get-Date)")
[void]$sb.AppendLine("串口: $Port @ 115200")
[void]$sb.AppendLine("=" * 64)
foreach ($r in $results) {
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("### $($r.Command)" + $(if ($r.Label) { "    [$($r.Label)]" } else { "" }))
    [void]$sb.AppendLine("-" * 40)
    [void]$sb.AppendLine($r.Output)
}
[System.IO.File]::WriteAllText($txtOut, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))

Head "采集完成"
Write-Host "  结果已保存: $txtOut" -ForegroundColor Green
Write-Host ""
Write-Host "  把这个文件的内容发出来，或者直接看上面的输出。" -ForegroundColor Cyan
