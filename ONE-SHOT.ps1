# ============================================================
#  ONE-SHOT.ps1 —— 串口一通就全自动推进
#
#  这是整个项目的主控脚本。串口模块（正确的 CH340）到了之后，
#  插上、接好三根线，双击本脚本，它自动完成：
#
#    阶段 1  连接串口（自动找 CH340，自动试波特率）
#    阶段 2  唤醒 shell、确认能收发
#    阶段 3  采集系统信息（身份/内核/分区/cmdline/网络/WiFi）
#    阶段 4  尝试 root（su -c）
#    阶段 5  提取设备树（/sys/firmware/fdt → 存盘）
#    阶段 6  打包所有结果到 reports\ 目录
#    阶段 7  打印下一步指令（给编译/移植用）
#
#  全程不断点。每一步的结果都落盘，即使中途失败也不丢数据。
#
#  用法：
#    .\ONE-SHOT.ps1                 # 全自动
#    .\ONE-SHOT.ps1 -Port COM5
#    .\ONE-SHOT.ps1 -SkipDts        # 跳过设备树（权限不够时）
# ============================================================
[CmdletBinding()]
param(
    [string]$Port,
    [int[]]$BaudList = @(115200, 57600, 38400, 1500000),
    [switch]$SkipDts
)

$ErrorActionPreference = 'Continue'
$ROOT = $PSScriptRoot
$REPORT = Join-Path $ROOT ("reports\" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $REPORT | Out-Null

$script:log = New-Object System.Collections.Generic.List[string]
function Log {
    param([string]$msg, [string]$color = 'Gray')
    $ts = (Get-Date).ToString('HH:mm:ss')
    $line = "[$ts] $msg"
    $script:log.Add($line)
    Write-Host $line -ForegroundColor $color
}
function Head($m) {
    Write-Host ""
    Write-Host ("=" * 66) -ForegroundColor DarkCyan
    Write-Host "  $m" -ForegroundColor Cyan
    Write-Host ("=" * 66) -ForegroundColor DarkCyan
}
function SaveText($name, $content) {
    $p = Join-Path $REPORT $name
    [System.IO.File]::WriteAllText($p, $content, (New-Object System.Text.UTF8Encoding($false)))
    Log "  已保存: $name ($($content.Length) 字符)" 'DarkGreen'
}

# ============================================================
# 阶段 1：找串口 + 开端口
# ============================================================
Head "阶段 1：连接串口"

$names = [System.IO.Ports.SerialPort]::GetPortNames()
if (-not $names -or $names.Count -eq 0) {
    Log "✗ 没有任何串口设备。USB-TTL 插好了吗？" 'Red'
    Log "  如果是 CH340，设备管理器应显示 'USB-SERIAL CH340 (COMx)'" 'Yellow'
    Log "  如果显示 'USB 串行设备'，那是 CDC 芯片（TX 有硬伤），需要换模块" 'Yellow'
    exit 1
}

# 优先选 CH340（通过 WMI 匹配）
$chPort = $null
try {
    $ch = Get-CimInstance Win32_PnPEntity -EA SilentlyContinue |
        Where-Object { $_.Name -match 'CH340|CH341|USB-SERIAL' -and $_.Name -match 'COM(\d+)' }
    if ($ch) {
        $m = [regex]::Match($ch[0].Name, 'COM(\d+)')
        if ($m.Success) { $chPort = $m.Value }
    }
} catch {}

if (-not $Port) {
    if ($chPort) { $Port = $chPort; Log "自动识别到 CH340: $Port" 'Green' }
    elseif ($names.Count -eq 1) { $Port = $names[0]; Log "唯一串口: $Port" 'Green' }
    else {
        Log "多个串口: $($names -join ', ')" 'Yellow'
        foreach ($n in $names) {
            $info = Get-CimInstance Win32_PnPEntity -EA SilentlyContinue | Where-Object { $_.Name -match $n }
            Log "    $n : $($info.Name)" 'Gray'
        }
        $Port = Read-Host "输入串口号"
    }
}

Log "目标串口: $Port"

# ============================================================
# 阶段 2：开端口 + 探测波特率 + 唤醒 shell
# ============================================================
Head "阶段 2：唤醒 shell"

$sp = $null
$goodBaud = $null

foreach ($baud in $BaudList) {
    Log "尝试波特率 $baud ..." 'Gray'
    $test = New-Object System.IO.Ports.SerialPort
    $test.PortName = $Port
    $test.BaudRate = $baud
    $test.Parity = [System.IO.Ports.Parity]::None
    $test.DataBits = 8
    $test.StopBits = [System.IO.Ports.StopBits]::One
    $test.Handshake = [System.IO.Ports.Handshake]::None
    $test.ReadTimeout = 300
    $test.WriteTimeout = 500
    $test.DtrEnable = $false
    $test.RtsEnable = $false

    try { $test.Open() } catch {
        Log "  打不开: $($_.Exception.Message)" 'Red'
        break
    }

    # 清缓冲
    Start-Sleep -Milliseconds 200
    try { $null = $test.ReadExisting() } catch {}

    # 发回车看是否有响应
    try { $test.Write("`r`n") } catch {}
    Start-Sleep -Milliseconds 600

    $got = ''
    try {
        $buf = New-Object byte[] 1024
        $end = (Get-Date).AddSeconds(1.5)
        $sb = New-Object System.Text.StringBuilder
        while ((Get-Date) -lt $end) {
            if ($test.BytesToRead -gt 0) {
                $n = $test.Read($buf, 0, $buf.Length)
                [void]$sb.Append([Text.Encoding]::UTF8.GetString($buf, 0, $n))
            } else { Start-Sleep -Milliseconds 40 }
        }
        $got = $sb.ToString()
    } catch {}

    if ($got.Trim()) {
        Log "  ✓ $baud 有响应（$($got.Length) 字符）" 'Green'
        $goodBaud = $baud
        $sp = $test
        $initial = $got
        break
    } else {
        Log "  ✗ $baud 无响应" 'DarkGray'
        $test.Close(); $test.Dispose()
    }
}

if (-not $sp) {
    Log "✗ 所有波特率都无响应。" 'Red'
    Log "  → 检查 TXD 是否接到盒子 RX（不是 TX！）" 'Yellow'
    Log "  → 检查 GND 是否共地" 'Yellow'
    Log "  → 如果模块是 CDC 芯片，TX 有硬伤，换 CH340" 'Yellow'
    exit 1
}

Log "串口已建立：$Port @ $goodBaud" 'Green'

# 通用读写函数
$script:rxBuf = New-Object byte[] 8192
function Send-Raw([string]$s) {
    $b = [Text.Encoding]::ASCII.GetBytes($s)
    $sp.Write($b, 0, $b.Length)
    try { $sp.BaseStream.Flush() } catch {}
}
function Read-Window([int]$ms = 2500, [int]$quiet = 600) {
    $sb = New-Object System.Text.StringBuilder
    $start = Get-Date; $last = Get-Date
    while (((Get-Date) - $start).TotalMilliseconds -lt $ms) {
        try {
            if ($sp.BytesToRead -gt 0) {
                $n = $sp.Read($script:rxBuf, 0, $script:rxBuf.Length)
                [void]$sb.Append([Text.Encoding]::UTF8.GetString($script:rxBuf, 0, $n))
                $last = Get-Date
            } elseif (((Get-Date) - $last).TotalMilliseconds -gt $quiet) { break }
        } catch {}
        Start-Sleep -Milliseconds 30
    }
    return $sb.ToString()
}
# 执行一条命令并取输出（自动探 CR/LF/CRLF）
function Exec-Cmd([string]$cmd, [int]$waitMs = 2500) {
    $null = Read-Window -ms 300 -quiet 150
    foreach ($term in @("`r`n", "`r", "`n")) {
        Send-Raw ($cmd + $term)
        Start-Sleep -Milliseconds 400
        $r = Read-Window -ms $waitMs -quiet 500
        if ($r -match [regex]::Escape($cmd.Split(' ')[0]) -or $r -match 'uid=|Linux|/dev|total|Mem') {
            return $r
        }
    }
    return (Read-Window -ms 800 -quiet 300)
}

# 唤醒 shell（有的需要敲回车）
$null = Exec-Cmd "" 800

# ============================================================
# 阶段 3：采集信息
# ============================================================
Head "阶段 3：采集系统信息"

$commands = [ordered]@{
    'id'                          = '身份'
    'uname -a'                    = '内核'
    'cat /proc/version'           = '内核build'
    'cat /proc/cmdline'           = '启动参数'
    'cat /proc/partitions'        = '分区(proc)'
    'ls -l /dev/block/by-name/'   = '分区(by-name)'
    'df -h'                       = '存储'
    'free -m'                     = '内存'
    'cat /proc/meminfo | head -5' = '内存详情'
    'ls /sys/class/net/'          = '网络接口'
    'getprop ro.product.model'    = '机型'
    'getprop ro.build.version.release' = '安卓版本'
    'getprop ro.build.display.id' = '构建号'
    'getprop ro.product.cpu.abilist' = 'CPU ABI'
    'getprop | grep -iE "wlan|wifi|bt"' = '无线属性'
    'ls /vendor/firmware/ 2>/dev/null | head -20' = 'vendor固件'
    'ls /system/lib/modules/ 2>/dev/null | head -30' = '内核模块'
    'mount'                       = '挂载表'
    'cat /proc/cpuinfo | head -20' = 'CPU信息'
}

$collected = [ordered]@{}
$i = 0
foreach ($cmd in $commands.Keys) {
    $i++
    $label = $commands[$cmd]
    Write-Host ("  [{0,2}/{1}] {2,-40}" -f $i, $commands.Count, $cmd) -NoNewline
    $out = Exec-Cmd $cmd
    $collected[$cmd] = $out

    # 精简预览
    $clean = ($out -replace '[^\x20-\x7E\r\n]', '.')
    $lines = @($clean -split "`r?`n" | Where-Object { $_.Trim() -and $_.Trim() -ne $cmd.Trim() })
    if ($lines.Count -gt 0) {
        Write-Host " ✓ $($lines.Count) 行" -ForegroundColor Green
    } else {
        Write-Host " (无输出)" -ForegroundColor DarkGray
    }
}

# 存盘
$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine("TBx1-2e 系统信息采集")
[void]$sb.AppendLine("时间: $(Get-Date)")
[void]$sb.AppendLine("串口: $Port @ $goodBaud")
[void]$sb.AppendLine("=" * 60)
foreach ($cmd in $collected.Keys) {
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("### $cmd    [$($commands[$cmd])]")
    [void]$sb.AppendLine("-" * 50)
    [void]$sb.AppendLine($collected[$cmd])
}
SaveText 'system-info.txt' $sb.ToString()

# ============================================================
# 阶段 4：尝试 root
# ============================================================
Head "阶段 4：尝试提权"

$rootOk = $false
$idOut = $collected['id']
Log "当前身份: $($idOut -replace '[^\x20-\x7E]','' -replace '\s+',' ' | ForEach-Object { $_.Trim() })" 'Gray'

Write-Host "  尝试 su -c id ..." -NoNewline
$suOut = Exec-Cmd "su -c id" 2000
if ($suOut -match 'uid=0') {
    Log "  ✓✓ 拿到 root！" 'Green'
    $rootOk = $true
    SaveText 'root-check.txt' "root 可用`n`n$suOut"
} else {
    Log "  ✗ su 不可用或无响应" 'Yellow'
    # 试试其他提权方式
    $tests = @('su 0 id', 'su root -c id', 'sudo -n id')
    foreach ($t in $tests) {
        Write-Host "  尝试 $t ..." -NoNewline
        $o = Exec-Cmd $t 1500
        if ($o -match 'uid=0') {
            Log "  ✓ 用 '$t' 拿到 root" 'Green'
            $rootOk = $true
            break
        } else {
            Log "  ✗" 'DarkGray'
        }
    }
}

# ============================================================
# 阶段 5：提取设备树
# ============================================================
if (-not $SkipDts) {
    Head "阶段 5：提取实机设备树"

    $dtsPaths = @{
        'fdt-sysfs' = '/sys/firmware/fdt'
        'dtb-part'  = '/dev/block/by-name/dtb'
    }

    $gotDts = $false
    foreach ($key in $dtsPaths.Keys) {
        $path = $dtsPaths[$key]
        Write-Host "  尝试从 $path 提取 ..." -NoNewline

        # 先看大小
        $szOut = Exec-Cmd "ls -l $path 2>/dev/null" 1200
        if ($szOut -match 'No such|not found|cannot') {
            Log "  路径不存在" 'DarkGray'
            continue
        }

        # 用 base64 编码回传（通过串口二进制不安全，base64 最稳）
        $enc = Exec-Cmd "which base64; base64 $path 2>/dev/null | head -1" 2000
        if ($enc -notmatch '^[A-Za-z0-9+/=]+$') {
            Log "  无法用 base64 读取（可能需要 root，或有 toybox 限制）" 'DarkGray'
            # 尝试 hexdump 替代
            $hex = Exec-Cmd "od -A n -t x1 $path 2>/dev/null | head -1" 1500
            if ($hex -match '[0-9a-f]{4}') {
                Log "  od 可用，改用 hex 分段提取" 'Yellow'
            }
            continue
        }

        Log "  ✓ base64 可用" 'Green'
        # 分段下载（每行 76 字符，按行数估算）
        # 先取总行数
        $wc = Exec-Cmd "base64 $path 2>/dev/null | wc -l" 1500
        $totalLines = 0
        if ($wc -match '(\d+)') { $totalLines = [int]$Matches[1] }
        Log "  设备树 base64 共 $totalLines 行（约 $([math]::Round($totalLines*57/1KB,0)) KB）" 'Gray'

        if ($totalLines -gt 0 -and $totalLines -lt 50000) {
            # 分批读取，每批 500 行
            $b64 = New-Object System.Text.StringBuilder
            $batch = 500
            $ok = $true
            for ($start = 1; $start -le $totalLines; $start += $batch) {
                $endLine = [Math]::Min($start + $batch - 1, $totalLines)
                Write-Host "    读取第 $start-$endLine 行 ..." -NoNewline
                $chunk = Exec-Cmd "base64 $path 2>/dev/null | sed -n '${start},${endLine}p'" 4000
                # 提取纯 base64 行
                $b64lines = @($chunk -split "`r?`n" | Where-Object { $_ -match '^[A-Za-z0-9+/=]+$' -and $_.Length -ge 4 })
                if ($b64lines.Count -gt 0) {
                    foreach ($l in $b64lines) { [void]$b64.Append($l) }
                    Log " ✓ $($b64lines.Count) 行" 'DarkGray'
                } else {
                    Log " ✗ 本批无有效数据" 'Red'
                    $ok = $false
                    break
                }
            }
            if ($ok -and $b64.Length -gt 100) {
                # 解码
                try {
                    $raw = [Convert]::FromBase64String($b64.ToString())
                    $dtbPath = Join-Path $REPORT 'live.dtb'
                    [System.IO.File]::WriteAllBytes($dtbPath, $raw)
                    Log "  ✓✓ 设备树已保存: live.dtb ($($raw.Length) 字节)" 'Green'
                    # 验证魔数 0xD00DFEED
                    if ($raw.Length -ge 4) {
                        $magic = [BitConverter]::ToUInt32($raw, 0)
                        if ($magic -eq 0xD00DFEED) {
                            Log "  ✓ 魔数正确 (0xD00DFEED)，是合法 dtb" 'Green'
                            $gotDts = $true
                        } else {
                            Log "  ⚠ 魔数 = 0x$($magic.ToString('X8'))，不是标准 dtb" 'Yellow'
                        }
                    }
                } catch {
                    Log "  ✗ base64 解码失败: $($_.Exception.Message)" 'Red'
                }
            }
        } else { Log "  行数异常，跳过" 'Red' }

        if ($gotDts) { break }
    }

    if (-not $gotDts) {
        Log "!" 'Yellow'
        Log "设备树没能提取。可能原因：" 'Yellow'
        Log "  · 没有 root 权限（需先 su）" 'Gray'
        Log "  · /sys/firmware/fdt 不存在（内核没暴露）" 'Gray'
        Log "  · sd 卡/emmc 的 dtb 分区名不对" 'Gray'
        SaveText 'dts-attempt.txt' "设备树提取失败`n`n探测过的路径:`n$($dtsPaths.Values -join "`n")`n`n当前权限: $($idOut)`nroot: $rootOk"
    }
}

# ============================================================
# 阶段 6：打包
# ============================================================
Head "阶段 6：打包结果"

# 保存完整日志
SaveText 'run-log.txt' ($script:log -join "`r`n")

# 生成一个 README 说明本次采集
$readme = @"
# TBx1-2e 采集报告

生成时间: $(Get-Date)
串口: $Port @ $goodBaud
root 权限: $(if($rootOk){'✓ 有'}else{'✗ 无'})
设备树: $(if($gotDts){'✓ live.dtb 已提取'}else{'✗ 未提取'})

## 文件说明
- system-info.txt  : 所有采集命令的原始输出
- run-log.txt      : 运行日志
- live.dtb         : 实机设备树（如果有）
- root-check.txt   : root 验证输出（如果有）
- dts-attempt.txt  : 设备树失败原因（如果失败）

## 下一步
$(if($gotDts){
"设备树已提取。执行以下命令反编译并与公开 SDK 对比：
   dtc -I dtb -O dts -o live.dts live.dtb
   对比 live.dts 与 hi3798mv320.dts，找出硬件差异节点"
}else{
"设备树未提取。先解决 root 权限，再重跑本脚本。"
})
"@
SaveText 'README.md' $readme

# ============================================================
# 阶段 7：下一步
# ============================================================
Head "完成"
Log "所有结果在: $REPORT" 'Green'
Write-Host ""
Log "把整个 reports 文件夹或 system-info.txt 发给我，我来分析。" 'Cyan'
if ($gotDts) {
    Log "特别重要：live.dtb 已拿到！这是判断能否换内核的关键。" 'Green'
}

$sp.Close()
$sp.Dispose()
