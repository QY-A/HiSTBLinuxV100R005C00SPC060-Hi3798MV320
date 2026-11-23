# ============================================================
#  windows-adb-setup.ps1
#  TBx1-2e（海思 Hi3798MV320 / Android 9）改造第一步：探路 + 部署
#
#  用法：
#    .\windows-adb-setup.ps1                     # 只探测，不改任何东西
#    .\windows-adb-setup.ps1 -Ip 192.168.1.23    # 直接连盒子并探测
#    .\windows-adb-setup.ps1 -Ip 192.168.1.23 -InstallApk C:\apk\Termux.apk
#    .\windows-adb-setup.ps1 -Ip 192.168.1.23 -EnterChroot
# ============================================================
[CmdletBinding()]
param(
    [string]$Ip,
    [string]$InstallApk,
    [switch]$EnterChroot,
    [string]$ChrootPath = "/data/local/linux"
)

$ErrorActionPreference = 'Continue'

function Write-Section($t) {
    Write-Host ""
    Write-Host ("=" * 62) -ForegroundColor DarkCyan
    Write-Host "  $t" -ForegroundColor Cyan
    Write-Host ("=" * 62) -ForegroundColor DarkCyan
}

function Test-Cmd($name) {
    return [bool](Get-Command $name -ErrorAction SilentlyContinue)
}

# ---------- 0. 找 adb ----------
Write-Section "0. 环境检查"

$adb = $null
if (Test-Cmd adb) { $adb = 'adb' }
else {
    $candidates = @(
        "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe",
        "$env:ProgramFiles\Android\platform-tools\adb.exe",
        "$PSScriptRoot\platform-tools\adb.exe"
    )
    foreach ($c in $candidates) { if (Test-Path $c) { $adb = $c; break } }
}
if (-not $adb) {
    Write-Host "[!] 没找到 adb。" -ForegroundColor Yellow
    Write-Host "    下载 platform-tools: https://developer.android.com/studio/releases/platform-tools"
    Write-Host "    解压后把 adb.exe 放到当前目录，或加到 PATH。"
    exit 1
}
Write-Host "[ok] adb = $adb"

# adb daemon 偶尔因临时目录不可写而起不来（沙箱/杀软/受限 Temp），回退到脚本目录
function Ensure-AdbServer {
    param([string]$AdbPath)
    $out = & $AdbPath start-server 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0 -or $out -match 'cannot open|failed to start daemon|could not read ok') {
        $tmp = Join-Path $PSScriptRoot '.tmp'
        New-Item -ItemType Directory -Force -Path $tmp | Out-Null
        $env:TMP = $tmp
        $env:TEMP = $tmp
        Write-Host "[..] adb daemon 起不来，已把 TMP/TEMP 重定向到 $tmp 后重试"
        & $AdbPath start-server 2>&1 | Out-Null
    }
}
Ensure-AdbServer -AdbPath $adb

# ---------- 1. 连接 ----------
Write-Section "1. 连接设备"

if ($Ip) {
    Write-Host "[..] adb connect ${Ip}:5555"
    & $adb connect "${Ip}:5555" | ForEach-Object { Write-Host "     $_" }
    Start-Sleep -Seconds 2
}

$devices = & $adb devices -l | Select-Object -Skip 1 | Where-Object { $_ -match '\S' }
if (-not $devices) {
    Write-Host "[!] 没有设备。" -ForegroundColor Yellow
    Write-Host "    检查：盒子已开机、和电脑同网段、已开 USB/网络调试。"
    Write-Host "    运营商固件常锁 adb —— 那就得先刷带 adb 权限的纯净固件（见 README 阶段1）。"
    exit 1
}
$devices | ForEach-Object { Write-Host "     $_" }

# ---------- 2. 采集信息 ----------
Write-Section "2. 设备信息"

$props = [ordered]@{
    '机型'        = 'ro.product.model'
    '厂商'        = 'ro.product.brand'
    'Android'     = 'ro.build.version.release'
    'SDK'         = 'ro.build.version.sdk'
    'CPU ABI'     = 'ro.product.cpu.abilist'
    '内核'        = 'ro.kernel.qemu'
    '编译指纹'    = 'ro.build.fingerprint'
}
foreach ($k in $props.Keys) {
    $v = (& $adb shell getprop $props[$k] 2>$null) -join ''
    Write-Host ("  {0,-10}: {1}" -f $k, $v.Trim())
}

$cpu = (& $adb shell "cat /proc/cpuinfo | grep -m1 -E 'Hardware|model name'" 2>$null) -join ''
Write-Host ("  {0,-11}: {1}" -f 'CPU', $cpu.Trim())

$uname = (& $adb shell uname -a 2>$null) -join ''
Write-Host ("  {0,-11}: {1}" -f 'uname', $uname.Trim())

Write-Host ""
Write-Host "  存储："
(& $adb shell df -h /data /storage/emulated 2>$null) | ForEach-Object { Write-Host "     $_" }

Write-Host ""
Write-Host "  内存："
(& $adb shell "free -m" 2>$null) | ForEach-Object { Write-Host "     $_" }

# ---------- 3. root 能力 ----------
Write-Section "3. root 能力（决定走 chroot 还是 proot）"

$idBefore = ((& $adb shell id 2>$null) -join '').Trim()
Write-Host "  adb shell id : $idBefore"

$isRoot = $idBefore -match 'uid=0'

if (-not $isRoot) {
    Write-Host "  [..] 尝试 adb root ..."
    $r = (& $adb root 2>&1) -join ' '
    Write-Host "       $($r.Trim())"
    Start-Sleep -Seconds 2
    & $adb wait-for-device 2>$null | Out-Null
    $idAfter = ((& $adb shell id 2>$null) -join '').Trim()
    Write-Host "  adb shell id : $idAfter"
    $isRoot = $idAfter -match 'uid=0'
}

if (-not $isRoot) {
    $suTest = ((& $adb shell "which su; ls /system/xbin/su /system/bin/su 2>/dev/null" 2>$null) -join '').Trim()
    if ($suTest) {
        Write-Host "  [ok] 系统里有 su：$suTest  —— 可以在盒子上点「允许」后拿 root。" -ForegroundColor Green
        $isRoot = $true
    }
}

Write-Host ""
if ($isRoot) {
    Write-Host "  结论：有 root -> 走 chroot（LinuxDeploy / 直接 mount+chroot），性能最好。" -ForegroundColor Green
} else {
    Write-Host "  结论：无 root -> 走 proot（Termux + proot-distro），损失 5~20% 性能。" -ForegroundColor Yellow
    Write-Host "        想要 root：刷「带 adb 权限 / 已 root」的纯净固件，见 README 阶段1。" -ForegroundColor Yellow
}

# ---------- 4. 装 APK ----------
if ($InstallApk) {
    Write-Section "4. 安装 APK"
    if (-not (Test-Path $InstallApk)) { Write-Host "[!] 文件不存在: $InstallApk" -ForegroundColor Red }
    else {
        Write-Host "[..] adb install -r `"$InstallApk`""
        & $adb install -r "$InstallApk" | ForEach-Object { Write-Host "     $_" }
    }
}

# ---------- 5. 进 chroot ----------
if ($EnterChroot) {
    Write-Section "5. 进入 chroot"
    if (-not $isRoot) {
        Write-Host "[!] 需要 root，当前不是 root，跳过。" -ForegroundColor Red
    } else {
        $cmd = @"
mount -t proc proc $ChrootPath/proc 2>/dev/null;
mount -t sysfs sys $ChrootPath/sys 2>/dev/null;
mount -o bind /dev $ChrootPath/dev 2>/dev/null;
mount -o bind /dev/pts $ChrootPath/dev/pts 2>/dev/null;
chroot $ChrootPath /bin/bash
"@
        Write-Host "[..] 挂载并 chroot 到 $ChrootPath"
        & $adb shell $cmd
    }
}

# ---------- 6. 收尾建议 ----------
Write-Section "6. 下一步"

if ($isRoot) {
@"
  1) 在盒子上装 LinuxDeploy，按 README 阶段2 的配置 Install + Start。
  2) 或者直接命令行建 chroot：
       mkdir -p $ChrootPath
       # 用 debootstrap 或把现成 arm64 rootfs 解到这个目录
  3) 装好后把 linuxdeploy-bootstrap.sh 拷进去执行：
       adb push .\linuxdeploy-bootstrap.sh /data/local/tmp/
       adb shell "chroot $ChrootPath /bin/bash -c 'bash /data/local/tmp/linuxdeploy-bootstrap.sh'"
"@ | Write-Host
} else {
@"
  1) adb push Termux.apk /data/local/tmp/ ; adb shell pm install -r /data/local/tmp/Termux.apk
     或直接：  .\windows-adb-setup.ps1 -Ip <ip> -InstallApk C:\apk\Termux.apk
  2) 盒子上打开 Termux：
       pkg install -y proot-distro
       proot-distro install debian
       proot-distro login debian
  3) 进 Debian 后跑 bootstrap：
       bash /root/linuxdeploy-bootstrap.sh
"@ | Write-Host
}
Write-Host ""
Write-Host "  完整方案见 README.md" -ForegroundColor Cyan
