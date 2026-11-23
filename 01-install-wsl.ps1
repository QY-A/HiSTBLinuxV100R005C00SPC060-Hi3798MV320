# ============================================================
#  01-install-wsl.ps1
#  为编译海思 SDK 搭建 WSL2 + Ubuntu 22.04 环境
#
#  用法：右键本文件 → "使用 PowerShell 运行"
#        或在“以管理员身份运行”的 PowerShell 里：
#        powershell -ExecutionPolicy Bypass -File .\01-install-wsl.ps1
#
#  会做：启用 WSL / 虚拟机平台 → 设置 WSL2 默认 → 安装 Ubuntu 22.04
#  装完必须重启电脑。
# ============================================================
[CmdletBinding()]
param(
    [string]$Distro = 'Ubuntu-22.04'
)

$ErrorActionPreference = 'Continue'
function Say($m, $c = 'Gray') { Write-Host $m -ForegroundColor $c }
function Step($n, $m) { Write-Host ""; Write-Host "[$n] $m" -ForegroundColor Cyan }

# ---------- 0. 管理员检查 ----------
Step 0 "检查权限"
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($id)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Say "需要管理员权限。" Red
    Say "请右键本文件 → 使用 PowerShell 运行（会自动请求提权），" Yellow
    Say "或打开管理员 PowerShell 后手动执行：" Yellow
    Say "    powershell -ExecutionPolicy Bypass -File `"$PSCommandPath`"" White
    Write-Host ""
    $ans = Read-Host "现在自动提权重试？(Y/n)"
    if ($ans -ne 'n') {
        Start-Process powershell -Verb RunAs -ArgumentList @(
            '-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$PSCommandPath`""
        )
    }
    exit
}
Say "已获得管理员权限。" Green

# ---------- 1. 系统版本 ----------
Step 1 "检查系统版本"
$build = [Environment]::OSVersion.Version.Build
Say "Windows Build = $build"
if ($build -lt 19041) {
    Say "Build 低于 19041，WSL2 支持不完整，建议先升级系统。" Red
}

# ---------- 2. 启用 Windows 功能 ----------
Step 2 "启用 WSL 与虚拟机平台（需要几分钟，请勿关闭窗口）"

function Enable-Feature-Dism($name, $label) {
    Write-Host "  -> $label ($name) ... " -NoNewline
    $r = & dism.exe /online /enable-feature /featurename:$name /all /norestart 2>&1 | Out-String
    if ($r -match '操作成功完成|The operation completed successfully|已成功|already enabled|已启用') {
        Say "OK" Green
    } elseif ($r -match '0x800f081e|0x800f0906') {
        Say "跳过（可能已启用或需要联网）" Yellow
    } else {
        Say "见下方详情" Yellow
        Say ($r.Trim() -split "`n" | Select-Object -Last 6 | Out-String).Trim() DarkGray
    }
}

Enable-Feature-Dism 'Microsoft-Windows-Subsystem-Linux' 'Windows Subsystem for Linux'
Enable-Feature-Dism 'VirtualMachinePlatform'            'Virtual Machine Platform'

# ---------- 2.5 重启检测（关键！不做这步后面会卡死） ----------
Step 2.5 "检查是否需要重启"

$needReboot = $false
if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') {
    $needReboot = $true
}
try {
    $pfr = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction Stop).PendingFileRenameOperations
    if ($pfr) { $needReboot = $true }
} catch {}

# 再看 wsl 功能是否真的激活了
$wslAlive = $false
$probe = & wsl.exe --status 2>&1 | Out-String
if ($probe -notmatch '未安装|not installed|未安装用于') { $wslAlive = $true }

if ($needReboot -or -not $wslAlive) {
    Say "系统有待重启的组件更新，WSL 功能还没激活。" Yellow
    Say "现在去装发行版会卡死（wsl.exe 会空转，不下载也不报错）。" Yellow
    Write-Host ""
    Write-Host "================================================================" -ForegroundColor Red
    Write-Host "  必须先重启电脑！" -ForegroundColor Red
    Write-Host "" -ForegroundColor Red
    Write-Host "  重启后重新运行本脚本，它会在功能生效后继续安装。" -ForegroundColor Yellow
    Write-Host "================================================================" -ForegroundColor Red
    Write-Host ""
    $ans = Read-Host "现在重启吗？(Y/n)"
    if ($ans -ne 'n') { Restart-Computer -Force }
    exit 0
}
Say "WSL 功能已激活，不需重启。" Green

# ---------- 3. 设置 WSL2 为默认 ----------
Step 3 "设置 WSL2 为默认版本"
$wslVer = & wsl.exe --version 2>&1 | Out-String
if ($wslVer -match 'WSL') {
    Say "WSL 已安装，版本信息：" Green
    Say ($wslVer.Trim()) DarkGray
    & wsl.exe --set-default-version 2 2>&1 | Out-Null
    Say "已设置默认版本 2" Green
} else {
    Say "WSL 尚未安装完成（重启后才生效），跳过此步。" Yellow
}

# ---------- 4. 安装发行版 ----------
Step 4 "安装 $Distro"

$installed = & wsl.exe -l -q 2>&1 | Out-String
if ($installed -match [regex]::Escape($Distro)) {
    Say "$Distro 已存在，跳过。" Green
} else {
    Say "Ubuntu 22.04 的 AppxBundle 实际大小 1065 MB（不是 500MB）" Yellow
    Say "视网速 5~30 分钟。下面会显示真实进度条。" Yellow
    Say "如果 3 分钟内进度条完全不动，Ctrl+C 停掉，改用 03-download-ubuntu.ps1 手动下载。" DarkGray
    Write-Host ""

    # 关键：不重定向输出。wsl.exe 的进度条是 ANSI 刷新，
    # 一旦被 | ForEach-Object 接管就会静默卡住（上一版就栽在这里）。
    try {
        $p = Start-Process -FilePath 'wsl.exe' `
                           -ArgumentList @('--install', '-d', $Distro, '--no-launch') `
                           -NoNewWindow -PassThru -Wait
        if ($p.ExitCode -eq 0) {
            Say "安装完成。" Green
        } else {
            Say "wsl --install 退出码 $($p.ExitCode)" Yellow
            Say "改用：powershell -ExecutionPolicy Bypass -File .\03-download-ubuntu.ps1" White
        }
    } catch {
        Say "调用失败：$($_.Exception.Message)" Red
        Say "改用：powershell -ExecutionPolicy Bypass -File .\03-download-ubuntu.ps1" White
    }
}

# ---------- 5. 结果 ----------
Step 5 "完成"
Write-Host @"

================================================================
  下一步：

  1) 【重要】重启电脑。WSL 功能需要重启才生效。

  2) 重启后打开 PowerShell，执行：
         wsl -d $Distro
     首次进入会让你设置 UNIX 用户名和密码（记住它）。

  3) 进入 Ubuntu 后，把 02-setup-build-env.sh 拷进去执行：
         # 在 Windows 侧执行：
         wsl -d $Distro -- bash /mnt/c/Users/$env:USERNAME/Desktop/dsh/tbx1-2e-linux-server/02-setup-build-env.sh

     或者先进入 Ubuntu，再执行：
         bash /mnt/c/Users/$env:USERNAME/Desktop/dsh/tbx1-2e-linux-server/02-setup-build-env.sh

  4) 检查是否成功：
         wsl -l -v          # 应该看到 VERSION = 2
================================================================
"@ -ForegroundColor Cyan
