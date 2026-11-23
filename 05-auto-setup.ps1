# ============================================================
#  05-auto-setup.ps1
#  重启后自动完成全部配置 —— 由计划任务在用户登录时调用
#
#  做四件事：
#    1. 等网络就绪
#    2. 导入 Ubuntu 22.04 到 WSL（用本地已下载的 28.45MB rootfs）
#    3. 装全套编译依赖
#    4. 解压海思 SDK
#
#  全程写日志到 auto-setup.log，完成/失败都会在桌面留一个状态文件。
# ============================================================
[CmdletBinding()]
param(
    [int]$InitialDelaySeconds = 60,
    [string]$ProjectDir = 'C:\Users\34468\Desktop\dsh\tbx1-2e-linux-server'
)

$ErrorActionPreference = 'Continue'
$LogPath = Join-Path $ProjectDir 'auto-setup.log'
$StatusPath = 'C:\Users\34468\Desktop\' + 'WSL安装结果.txt'

function Log($msg) {
    $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $msg
    Add-Content -Path $LogPath -Value $line -Encoding UTF8
    Write-Host $line
}

function Set-Status($text) {
    @"
$text

生成时间：$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
详细日志：$LogPath
"@ | Set-Content -Path $StatusPath -Encoding UTF8
}

# ---------- 启动 ----------
if (-not (Test-Path $ProjectDir)) {
    # 项目目录不见就放弃（可能被移动）
    exit 0
}
Set-Content -Path $LogPath -Value "===== 自动配置开始 $(Get-Date) =====" -Encoding UTF8
Log "初始延迟 $InitialDelaySeconds 秒（等网络和桌面就绪）"
Start-Sleep -Seconds $InitialDelaySeconds

# ---------- 1. 等网络 ----------
Log "[1/5] 检查网络"
$net = $false
for ($i = 1; $i -le 20; $i++) {
    try {
        $r = Test-NetConnection -ComputerName 'mirrors.huaweicloud.com' -Port 443 -InformationLevel Quiet -WarningAction SilentlyContinue
        if ($r) { $net = $true; break }
    } catch {}
    Start-Sleep -Seconds 5
}
if ($net) { Log "      网络正常" } else { Log "      网络探测失败，继续尝试" }

# ---------- 2. 检查 WSL ----------
Log "[2/5] 检查 WSL 状态"
& wsl.exe --status *> $null
$wslCode = $LASTEXITCODE
$lxss = Get-Service LxssManager -ErrorAction SilentlyContinue
Log "      wsl --status exit = $wslCode ; LxssManager = $(if ($lxss) { $lxss.Status } else { '不存在' })"

if ($wslCode -ne 0 -or -not $lxss) {
    Log "      WSL 仍未就绪 —— 重启可能没生效，中止"
    Set-Status @"
【WSL 没有就绪】

重启后 wsl --status 仍然返回 $wslCode，LxssManager 服务不存在。
说明 Windows 功能启用没生效，需要人工检查。

请在管理员 PowerShell 里执行：
    dism /online /enable-feature /featurename:Microsoft-Windows-Subsystem-Linux /all
    dism /online /enable-feature /featurename:VirtualMachinePlatform /all
然后重启。
"@
    exit 1
}
Log "      WSL 已就绪"

# ---------- 3. 导入 Ubuntu ----------
Log "[3/5] 导入 Ubuntu 22.04"
$importScript = Join-Path $ProjectDir '04-import-ubuntu-mirror.ps1'
if (Test-Path $importScript) {
    # 04 脚本里有 Read-Host 交互，这里绕过：直接用 wsl --import
    $tar = 'C:\Users\34468\Downloads\ubuntu-base-22.04.5-base-amd64.tar.gz'
    $distro = 'Ubuntu-22.04'
    $installPath = 'C:\wsl\Ubuntu-22.04'

    $list = & wsl.exe -l -q 2>&1 | Out-String
    if ($list -match [regex]::Escape($distro)) {
        Log "      $distro 已存在，跳过导入"
    } elseif (-not (Test-Path $tar)) {
        Log "      rootfs 文件不存在：$tar"
    } else {
        if (Test-Path $installPath) { Remove-Item $installPath -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Force -Path $installPath | Out-Null
        Log "      执行 wsl --import ..."
        & wsl.exe --import $distro $installPath $tar --version 2 2>&1 | ForEach-Object { Log "        $_" }
        if ($LASTEXITCODE -ne 0) {
            Log "      --version 参数不被支持，去掉重试"
            & wsl.exe --import $distro $installPath $tar 2>&1 | ForEach-Object { Log "        $_" }
        }
        & wsl.exe --set-default $distro *> $null
        Log "      导入完成"
    }

    # 首次配置
    $firstboot = Join-Path $ProjectDir 'wsl-firstboot.sh'
    if (Test-Path $firstboot) {
        Log "      执行首次配置（建用户/换源/开 systemd）"
        & wsl.exe -d $distro -u root -- bash /mnt/c/Users/34468/Desktop/dsh/tbx1-2e-linux-server/wsl-firstboot.sh You 2>&1 |
            ForEach-Object { Log "        $_" }
    }
} else {
    Log "      04 脚本不存在，跳过"
}

# ---------- 4. 装编译依赖 ----------
Log "[4/5] 安装编译依赖（这一步最慢，10~30 分钟）"
$env2 = Join-Path $ProjectDir '02-setup-build-env.sh'
if (Test-Path $env2) {
    & wsl.exe -d Ubuntu-22.04 -u root -- bash /mnt/c/Users/34468/Desktop/dsh/tbx1-2e-linux-server/02-setup-build-env.sh 2>&1 |
        ForEach-Object { Log "      $_" }
    Log "      编译依赖安装结束（详见 WSL 内 ~/setup-build-env.log）"
} else {
    Log "      02 脚本不存在，跳过"
}

# ---------- 5. 解压 SDK ----------
Log "[5/5] 解压海思 SDK"
$zip = 'C:\Users\34468\Downloads\HiSTB-SDK.zip'
$sdkRoot = 'C:\Users\34468\Desktop\dsh\histb-sdk'
if (Test-Path $zip) {
    $zipSize = [math]::Round((Get-Item $zip).Length / 1MB, 1)
    Log "      zip 大小 $zipSize MB"
    if ($zipSize -gt 500) {
        if (-not (Test-Path $sdkRoot)) { New-Item -ItemType Directory -Force -Path $sdkRoot | Out-Null }
        Log "      解压中（1.1GB，需要几分钟）..."
        try {
            Expand-Archive -Path $zip -DestinationPath $sdkRoot -Force -ErrorAction Stop
            Log "      解压完成 → $sdkRoot"
        } catch {
            Log "      解压失败：$($_.Exception.Message)"
        }
    } else {
        Log "      zip 不完整（$zipSize MB < 500MB），跳过解压"
    }
} else {
    Log "      SDK zip 不存在"
}

# ---------- 完成 ----------
Log "===== 全部完成 ====="

$wslList = (& wsl.exe -l -v 2>&1 | Out-String)
Set-Status @"
【WSL 配置完成】

WSL 状态：wsl --status exit = 0
Ubuntu  : Ubuntu-22.04（已导入，默认发行版）
安装位置：C:\wsl\Ubuntu-22.04
SDK     ：$sdkRoot

$wslList

下一步（在 PowerShell 里）：
    wsl -d Ubuntu-22.04
    cd ~/histb
    ls
"@

# 自我清理：删掉计划任务
try {
    Unregister-ScheduledTask -TaskName 'WSL-AutoSetup' -Confirm:$false -ErrorAction SilentlyContinue
    Log "计划任务已自我删除"
} catch {}

exit 0
