# ============================================================
#  03-download-ubuntu.ps1
#  手动下载并安装 Ubuntu 22.04 —— 进度条可见，可断点续传
#
#  用于 wsl --install 卡住不动的场合。
#
#  用法：
#    powershell -ExecutionPolicy Bypass -File .\03-download-ubuntu.ps1
#
#  前提：电脑已经重启过，wsl --status 能正常输出。
# ============================================================
[CmdletBinding()]
param(
    [string]$OutFile = "$env:USERPROFILE\Downloads\Ubuntu2204.AppxBundle",
    [string]$Url = 'https://aka.ms/wslubuntu2204'
)

$ErrorActionPreference = 'Continue'
function Say($m, $c = 'Gray') { Write-Host $m -ForegroundColor $c }
function Head($m) {
    Write-Host ""
    Write-Host ("=" * 60) -ForegroundColor DarkCyan
    Write-Host "  $m" -ForegroundColor Cyan
    Write-Host ("=" * 60) -ForegroundColor DarkCyan
}

# ---------- 0. 前置检查 ----------
Head "0. 检查 WSL 是否已激活"

# 用 exit code 判断，不用中文文本匹配：wsl.exe 输出是 UTF-16LE，
# 在 PowerShell 里会解成乱码，文本匹配必然误判。
& wsl.exe --status *> $null
$wslCode = $LASTEXITCODE
$lxss = Get-Service LxssManager -ErrorAction SilentlyContinue
Write-Host "  wsl --status exit = $wslCode   LxssManager = $(if ($lxss) { $lxss.Status } else { '不存在' })"

if ($wslCode -ne 0 -or -not $lxss) {
    Say "WSL 功能还没激活 —— 说明电脑还没重启，或功能没启用成功。" Red
    Say ""
    Say "请先：" Yellow
    Say "  1) 运行 01-install-wsl.ps1（以管理员身份）" White
    Say "  2) 重启电脑" White
    Say "  3) 再运行本脚本" White
    Say ""
    Say "提示：如果你只是想把环境搭起来，用 04-import-ubuntu-mirror.ps1 更好——" Cyan
    Say "      它只下 28.5MB（国内镜像 3 秒），不用下 1065MB 的 AppxBundle。" Cyan
    exit 1
}
Say "WSL 已激活，可以继续。" Green

# ---------- 1. 准备 ----------
Head "1. 下载 Ubuntu 22.04"

$outDir = Split-Path $OutFile -Parent
if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }

$existing = 0
if (Test-Path $OutFile) {
    $existing = (Get-Item $OutFile).Length
    Say "发现已下载的部分：$([math]::Round($existing/1MB,1)) MB，将断点续传。" Yellow
}

Say "目标文件：$OutFile"
Say "源      ：$Url"
Say "总大小  ：约 1065 MB"
Write-Host ""

if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) {
    Say "找不到 curl.exe（Windows 10 1803+ 自带）。改用 BITS 传输。" Yellow
    try {
        Start-BitsTransfer -Source $Url -Destination $OutFile -DisplayName 'Ubuntu 22.04'
        Say "BITS 下载完成。" Green
    } catch {
        Say "BITS 也失败：$($_.Exception.Message)" Red
        exit 1
    }
} else {
    # curl 自带进度条；-C - 断点续传；--retry 抗抖动
    Say "开始下载（进度条由 curl 显示，中断后重跑本脚本可续传）..." Cyan
    Write-Host ""
    & curl.exe -L -C - --retry 3 --retry-delay 2 -o "$OutFile" "$Url"
    $code = $LASTEXITCODE
    Write-Host ""
    if ($code -ne 0) {
        Say "curl 退出码 $code —— 下载未完成。" Red
        Say "重新运行本脚本可继续下载（已下的部分不会丢）。" Yellow
        $now = if (Test-Path $OutFile) { [math]::Round((Get-Item $OutFile).Length/1MB,1) } else { 0 }
        Say "当前已下载：$now MB / 1065 MB"
        exit 1
    }
    Say "下载完成。" Green
}

$size = (Get-Item $OutFile).Length
Say "文件大小：$([math]::Round($size/1MB,1)) MB"
if ($size -lt 800MB) {
    Say "文件偏小，可能没下完。重跑本脚本续传。" Yellow
    exit 1
}

# ---------- 2. 安装 ----------
Head "2. 安装 Appx 包"

Say "执行 Add-AppxPackage ..." Cyan
try {
    Add-AppxPackage -Path $OutFile -ErrorAction Stop
    Say "安装成功。" Green
} catch {
    Say "Add-AppxPackage 失败：$($_.Exception.Message)" Red
    Say ""
    Say "常见原因与处理：" Yellow
    Say "  · 已安装过 -> 先 Get-AppxPackage *Ubuntu* | Remove-AppxPackage" White
    Say "  · 需要开发者模式 -> 设置 → 系统 → 开发者选项 → 打开" White
    Say "  · 包损坏 -> 删掉文件重新下载" White
    exit 1
}

# ---------- 3. 首次初始化 ----------
Head "3. 首次初始化（设置 UNIX 用户名和密码）"

Say "接下来会启动 Ubuntu，要求你输入用户名和密码。" Cyan
Say "密码输入时不显示字符，这是正常的。" DarkGray
Write-Host ""
$ans = Read-Host "现在启动吗？(Y/n)"
if ($ans -ne 'n') {
    $exe = Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WindowsApps" -Filter 'ubuntu*.exe' -ErrorAction SilentlyContinue |
           Select-Object -First 1
    if ($exe) {
        Say "启动 $($exe.Name) ..." Green
        & $exe.FullName
    } else {
        Say "没在 WindowsApps 里找到 ubuntu*.exe。" Yellow
        Say "手动启动：开始菜单搜 'Ubuntu 22.04' 或 'Ubuntu'" White
    }
}

# ---------- 4. 验证 ----------
Head "4. 验证"
Write-Host @"
  在 PowerShell 里执行：

     wsl -l -v
     # 应该看到：  NAME            STATE           VERSION
     #             Ubuntu-22.04    Running         2

     # 进入系统
     wsl -d Ubuntu-22.04

  然后跑编译环境脚本：
     bash /mnt/c/Users/$env:USERNAME/Desktop/dsh/tbx1-2e-linux-server/02-setup-build-env.sh

"@ -ForegroundColor Cyan
