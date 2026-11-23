# ============================================================
#  serial-monitor.ps1
#  TTL 串口监视器 —— 连 TBx1-2e 的调试串口，看启动日志、敲命令
#
#  不需要装 PuTTY。
#
#  用法：
#    .\serial-monitor.ps1                       # 列出所有串口
#    .\serial-monitor.ps1 -Port COM3            # 连接 COM3（115200）
#    .\serial-monitor.ps1 -Port COM3 -Baud 57600
#    .\serial-monitor.ps1 -Port COM3 -LogFile box.log   # 同时存日志
#
#  连上之后：
#    - 直接敲键盘 = 往串口发字符（用来中断 u-boot）
#    - 按 Ctrl+] 退出
#    - 按 Ctrl+L 清屏
# ============================================================
[CmdletBinding()]
param(
    [string]$Port,
    [int]$Baud = 115200,
    [string]$LogFile
)

$ErrorActionPreference = 'Stop'

function Write-Head($t) {
    Write-Host ""
    Write-Host ("=" * 58) -ForegroundColor DarkCyan
    Write-Host "  $t" -ForegroundColor Cyan
    Write-Host ("=" * 58) -ForegroundColor DarkCyan
}

# ---------- 列出串口 ----------
Write-Head "可用串口"

$names = [System.IO.Ports.SerialPort]::GetPortNames()
if (-not $names -or $names.Count -eq 0) {
    Write-Host "  没有检测到串口设备。" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  排查：" -ForegroundColor Gray
    Write-Host "    1) USB-TTL 模块插好了吗（设备管理器 → 端口(COM 和 LPT)）" -ForegroundColor Gray
    Write-Host "    2) CH340 驱动装了吗（Win11 通常自动装；不行去 wch.cn 下）" -ForegroundColor Gray
    Write-Host "    3) 换一个 USB 口试试（优先 USB 2.0 口）" -ForegroundColor Gray
    exit 1
}
foreach ($n in $names) {
    $desc = ''
    try {
        $wmi = Get-CimInstance Win32_PnPEntity -Filter "Caption like '%$n%'" -ErrorAction SilentlyContinue
        if ($wmi) { $desc = ($wmi | Select-Object -First 1).Caption }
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
        $sel = Read-Host "  输入串口号（如 COM3，直接回车取消）"
        if ([string]::IsNullOrWhiteSpace($sel)) { exit 0 }
        $Port = $sel.Trim().ToUpper()
    }
}

# ---------- 打开端口 ----------
Write-Head "连接 $Port @ $Baud 8N1"

$sp = New-Object System.IO.Ports.SerialPort
$sp.PortName    = $Port
$sp.BaudRate    = $Baud
$sp.Parity      = [System.IO.Ports.Parity]::None
$sp.DataBits    = 8
$sp.StopBits    = [System.IO.Ports.StopBits]::One
$sp.Handshake   = [System.IO.Ports.Handshake]::None
$sp.ReadTimeout = 500
$sp.WriteTimeout = 500
$sp.DtrEnable = $true
$sp.RtsEnable = $true

try {
    $sp.Open()
} catch {
    Write-Host "  打开失败：$($_.Exception.Message)" -ForegroundColor Red
    Write-Host "  常见原因：端口被 PuTTY/其他工具占用，或模块没插好" -ForegroundColor Yellow
    exit 1
}
Write-Host "  已连接。" -ForegroundColor Green

$logger = $null
if ($LogFile) {
    try {
        $logger = New-Object System.IO.StreamWriter($LogFile, $true, [System.Text.Encoding]::UTF8)
        $logger.AutoFlush = $true
        Write-Host "  日志：$LogFile" -ForegroundColor Green
    } catch {
        Write-Host "  日志文件创建失败，继续不记录" -ForegroundColor Yellow
    }
}

Write-Host ""
Write-Host "  现在给盒子上电，日志会实时出来。" -ForegroundColor Cyan
Write-Host "  敲任意键 = 发送到串口（用来中断 u-boot）。Ctrl+] 退出。" -ForegroundColor DarkGray
Write-Host ""

$buffer = New-Object System.Text.StringBuilder
$lastFlush = Get-Date

try {
    while ($true) {
        # --- 串口 -> 屏幕 ---
        try {
            if ($sp.BytesToRead -gt 0) {
                $chunk = $sp.ReadExisting()
                Write-Host -NoNewline $chunk
                if ($logger) { $logger.Write($chunk) }
            }
        } catch [TimeoutException] {
        } catch {
            # 设备被拔掉会到这里
            Write-Host ""
            Write-Host "  [串口断开] $($_.Exception.Message)" -ForegroundColor Red
            break
        }

        # --- 键盘 -> 串口 ---
        try {
            if ([Console]::KeyAvailable) {
                $key = [Console]::ReadKey($true)
                if ($key.Modifiers -band [ConsoleModifiers]::Control) {
                    if ($key.Key -eq 'O' -or $key.Key -eq ']') { break }   # Ctrl+] 退出
                    if ($key.Key -eq 'L') { Clear-Host; continue }          # Ctrl+L 清屏
                }
                if ($key.Key -eq 'Enter') {
                    $sp.Write("`r`n")
                } elseif ($key.Key -eq 'Backspace') {
                    $sp.Write([char]8)
                } elseif ($key.KeyChar) {
                    $sp.Write([string]$key.KeyChar)
                }
            }
        } catch {
            # 非交互环境（比如重定向）时 KeyAvailable 会抛异常，忽略
        }

        Start-Sleep -Milliseconds 15

        # 每 5 秒 flush 一次日志
        if ($logger -and ((Get-Date) - $lastFlush).TotalSeconds -gt 5) {
            $logger.Flush(); $lastFlush = Get-Date
        }
    }
}
finally {
    if ($sp.IsOpen) { $sp.Close() }
    $sp.Dispose()
    if ($logger) { $logger.Flush(); $logger.Close() }
    Write-Host ""
    Write-Host ""
    Write-Host "  已断开。$(if($LogFile){"日志已保存到 $LogFile"})" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  如果日志里看到这些东西，说明通道正常：" -ForegroundColor Gray
    Write-Host "    Bootrom start / Hiboot / DDR / Fastboot / eMMC / Booting Linux" -ForegroundColor DarkGray
    Write-Host "  如果全是乱码 -> 波特率不对，试 57600 或 38400" -ForegroundColor Gray
    Write-Host "  如果没输出   -> TX/RX 接反了，交换那两根" -ForegroundColor Gray
}
