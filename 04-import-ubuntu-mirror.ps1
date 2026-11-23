# ============================================================
#  04-import-ubuntu-mirror.ps1
#  用国内镜像的 Ubuntu Base 直接导入 WSL —— 28.5MB，几秒下完
#
#  为什么比 wsl --install 快 90 倍：
#    wsl --install 从微软 Azure 拉 1065MB 的 AppxBundle
#      - 实测 aka.ms 国内速度 0.09 MB/s → 约 3.3 小时
#    本脚本从国内镜像拉 28.5MB 的 ubuntu-base rootfs
#      - 实测华为云 8.12 MB/s / 清华 6.28 MB/s → 3~5 秒
#    然后 wsl --import 导入，效果等价。
#
#  前提：电脑已重启，wsl --status 能正常输出。
#
#  用法：
#    powershell -ExecutionPolicy Bypass -File .\04-import-ubuntu-mirror.ps1
# ============================================================
[CmdletBinding()]
param(
    [string]$DistroName = 'Ubuntu-22.04',
    [string]$InstallPath = 'C:\wsl\Ubuntu-22.04',
    [string]$Version = '22.04.5'
)

$ErrorActionPreference = 'Continue'
function Say($m, $c = 'Gray') { Write-Host $m -ForegroundColor $c }
function Head($m) {
    Write-Host ""
    Write-Host ("=" * 62) -ForegroundColor DarkCyan
    Write-Host "  $m" -ForegroundColor Cyan
    Write-Host ("=" * 62) -ForegroundColor DarkCyan
}

$File = "ubuntu-base-$Version-base-amd64.tar.gz"
$Mirrors = [ordered]@{
    '华为云'   = "https://mirrors.huaweicloud.com/ubuntu-cdimage/ubuntu-base/releases/22.04/release/$File"
    '清华TUNA' = "https://mirrors.tuna.tsinghua.edu.cn/ubuntu-cdimage/ubuntu-base/releases/22.04/release/$File"
    '阿里云'   = "https://mirrors.aliyun.com/ubuntu-cdimage/ubuntu-base/releases/22.04/release/$File"
}

# ---------- 0. 前置检查 ----------
Head "0. 检查 WSL 是否已激活"

# 注意：不能用中文文本匹配判断 —— wsl.exe 输出是 UTF-16LE，
# 在 PowerShell 里解码成乱码，'未安装' 永远匹配不上。改用 exit code。
& wsl.exe --status *> $null
$wslCode = $LASTEXITCODE
& wsl.exe --version *> $null
$verCode = $LASTEXITCODE
$lxss = Get-Service LxssManager -ErrorAction SilentlyContinue

Write-Host "  wsl --status  exit = $wslCode"
Write-Host "  wsl --version exit = $verCode"
Write-Host "  LxssManager       = $(if ($lxss) { $lxss.Status } else { '不存在' })"

if ($wslCode -ne 0 -or -not $lxss) {
    Say ""
    Say "WSL 功能还没激活。" Red
    Say ""
    Say "必须先重启电脑。步骤：" Yellow
    Say "  1) 以管理员运行 01-install-wsl.ps1（只做启用功能，然后提示重启）" White
    Say "  2) 重启" White
    Say "  3) 回来运行本脚本（重启后 exit 会变成 0）" White
    exit 1
}
Say "WSL 已激活。" Green

$wslVer = (& wsl.exe --version 2>&1 | Out-String)
if ($wslVer -match 'WSL') { Say ($wslVer.Trim()) DarkGray }

# ---------- 1. 测速选源 ----------
Head "1. 测速选最快的镜像"

$tmp = Join-Path $env:TEMP 'wsl-speedtest.bin'
$best = $null
$bestSpeed = 0

foreach ($k in $Mirrors.Keys) {
    $u = $Mirrors[$k]
    Write-Host ("  {0,-10} 探测中 ... " -f $k) -NoNewline
    if (Test-Path $tmp) { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
    $w = & curl.exe -s -L -o $tmp --max-time 5 -w "%{speed_download} %{http_code}" $u 2>$null
    $p = ($w -split '\s+')
    $spd = 0.0
    if ($p.Count -ge 2) { $spd = [double]$p[0] }
    $mbps = [math]::Round($spd / 1MB, 2)
    if ($spd -gt $bestSpeed) { $bestSpeed = $spd; $best = @{ Name = $k; Url = $u } }
    Say "$mbps MB/s" $(if ($spd -gt 0) { 'Green' } else { 'Red' })
}
if (Test-Path $tmp) { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }

if (-not $best) {
    Say "所有镜像都探测失败，检查网络。" Red
    exit 1
}
Say ""
Say ("选用：{0}  ({1} MB/s)" -f $best.Name, [math]::Round($bestSpeed / 1MB, 2)) Green

# ---------- 2. 下载 ----------
Head "2. 下载 Ubuntu Base rootfs（28.5 MB）"

$tarDir = Join-Path $env:USERPROFILE 'Downloads'
if (-not (Test-Path $tarDir)) { New-Item -ItemType Directory -Force -Path $tarDir | Out-Null }
$tar = Join-Path $tarDir $File

if ((Test-Path $tar) -and (Get-Item $tar).Length -gt 20MB) {
    Say "已存在完整文件，跳过下载：$tar" Green
} else {
    Say "源：$($best.Url)" DarkGray
    Say "目标：$tar" DarkGray
    Write-Host ""
    & curl.exe -L -C - --retry 3 -# -o "$tar" $best.Url
    if ($LASTEXITCODE -ne 0) { Say "下载失败（退出码 $LASTEXITCODE）" Red; exit 1 }
}
$sz = [math]::Round((Get-Item $tar).Length / 1MB, 1)
Say "文件大小：$sz MB"
if ($sz -lt 20) { Say "文件不完整，重跑本脚本。" Red; exit 1 }

# ---------- 3. 导入 ----------
Head "3. 导入为 WSL 发行版"

$existing = & wsl.exe -l -q 2>&1 | Out-String
if ($existing -match [regex]::Escape($DistroName)) {
    Say "$DistroName 已存在。" Yellow
    $ans = Read-Host "要覆盖吗？会删除现有数据 (y/N)"
    if ($ans -eq 'y') {
        & wsl.exe --terminate $DistroName 2>&1 | Out-Null
        & wsl.exe --unregister $DistroName 2>&1 | Out-Null
        Say "已移除旧的。" Green
    } else {
        Say "保留现有发行版，退出。" Yellow
        exit 0
    }
}

if (Test-Path $InstallPath) {
    Say "安装目录已存在：$InstallPath" Yellow
    $ans = Read-Host "清空重建？(y/N)"
    if ($ans -eq 'y') { Remove-Item $InstallPath -Recurse -Force }
    else { Say "换用新目录或手动处理后再跑。" Red; exit 1 }
}
New-Item -ItemType Directory -Force -Path $InstallPath | Out-Null

Say "执行 wsl --import ..." Cyan
& wsl.exe --import $DistroName $InstallPath $tar --version 2
if ($LASTEXITCODE -ne 0) {
    Say "导入失败（退出码 $LASTEXITCODE）" Red
    Say "常见原因：WSL 版本太旧不支持 --version 参数，去掉后重试。" Yellow
    & wsl.exe --import $DistroName $InstallPath $tar
    if ($LASTEXITCODE -ne 0) { exit 1 }
}
& wsl.exe --set-default $DistroName 2>&1 | Out-Null
Say "导入完成，已设为默认发行版。" Green

# ---------- 4. 首次配置 ----------
Head "4. 首次配置"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$firstboot = Join-Path $scriptDir 'wsl-firstboot.sh'

if (Test-Path $firstboot) {
    Say "执行首次配置脚本（换源 / 建用户 / 装 sudo）..." Cyan
    # Windows 路径 -> WSL 路径
    $wslPath = '/mnt/' + ($firstboot.Substring(0,1).ToLower()) + ($firstboot.Substring(2) -replace '\\','/')
    $winUser = $env:USERNAME
    & wsl.exe -d $DistroName -u root -- bash "$wslPath" "$winUser"
} else {
    Say "没找到 wsl-firstboot.sh，跳过（手动配置见下）。" Yellow
}

# ---------- 5. 验证 ----------
Head "5. 验证"

Write-Host @"
  wsl -l -v
  # 期望： Ubuntu-22.04   Running   2

  进入系统：
     wsl -d $DistroName

  然后装编译环境：
     bash /mnt/c/Users/$env:USERNAME/Desktop/dsh/tbx1-2e-linux-server/02-setup-build-env.sh

  磁盘位置：$InstallPath
     （整个 ext4.vhdx 在这里，可以随时备份/移动）

"@ -ForegroundColor Cyan
