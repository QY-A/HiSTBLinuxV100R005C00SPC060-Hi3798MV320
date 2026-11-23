#!/bin/bash
# ============================================================
#  02-setup-build-env.sh
#  在 WSL2 / Ubuntu 里搭建海思 SDK 编译环境
#
#  用法（Windows PowerShell 里）：
#     wsl -d Ubuntu-22.04 -- bash /mnt/c/Users/你的用户名/Desktop/dsh/tbx1-2e-linux-server/02-setup-build-env.sh
#
#  或者先进入 Ubuntu 再执行：
#     bash /mnt/c/Users/.../02-setup-build-env.sh
#
#  幂等：可以重复跑，已装的东西会跳过。
# ============================================================
set -uo pipefail

WORKDIR="$HOME/histb"
LOG="$HOME/setup-build-env.log"
exec > >(tee -a "$LOG") 2>&1

echo "=================================================="
echo "  海思 SDK 编译环境搭建"
echo "  $(date)"
echo "  日志: $LOG"
echo "=================================================="

# ---------- 0. 环境自检 ----------
echo ""
echo "[0] 环境自检"
. /etc/os-release 2>/dev/null || true
echo "  发行版 : ${PRETTY_NAME:-unknown}"
echo "  内核   : $(uname -r)"
echo "  架构   : $(uname -m)"
echo "  内存   : $(free -h | awk '/^Mem:/{print $2}')"
echo "  磁盘   : $(df -h "$HOME" | awk 'NR==2{print $4" 可用"}')"

if [ "$(id -u)" = "0" ]; then
  SUDO=""
else
  SUDO="sudo"
fi
echo "  提权   : ${SUDO:-已是 root}"

# ---------- 1. 换源 ----------
echo ""
echo "[1] 配置 apt 源"
CODENAME=$(. /etc/os-release && echo "${VERSION_CODENAME:-jammy}")
if ! grep -qi "tuna" /etc/apt/sources.list 2>/dev/null; then
  echo "  切换到清华源 ($CODENAME)"
  if [ -f /etc/apt/sources.list ]; then
    cp /etc/apt/sources.list "/etc/apt/sources.list.bak.$(date +%s)" 2>/dev/null || true
  fi
  $SUDO tee /etc/apt/sources.list >/dev/null <<EOF
deb https://mirrors.tuna.tsinghua.edu.cn/ubuntu/ $CODENAME main restricted universe multiverse
deb https://mirrors.tuna.tsinghua.edu.cn/ubuntu/ $CODENAME-updates main restricted universe multiverse
deb https://mirrors.tuna.tsinghua.edu.cn/ubuntu/ $CODENAME-backports main restricted universe multiverse
deb https://mirrors.tuna.tsinghua.edu.cn/ubuntu/ $CODENAME-security main restricted universe multiverse
EOF
else
  echo "  已配置国内源，跳过"
fi

export DEBIAN_FRONTEND=noninteractive
$SUDO apt-get update -qq || echo "  [!] apt update 有报错，继续"

# ---------- 2. 基础编译工具 ----------
echo ""
echo "[2] 安装基础编译工具链"
BASE="build-essential gcc g++ make cmake pkg-config \
      bison flex bc gawk gettext \
      git curl wget ca-certificates rsync \
      unzip zip tar xz-utils p7zip-full \
      python3 python3-pip python-is-python3 \
      vim tmux htop net-tools iproute2 \
      file tree less"
$SUDO apt-get install -y --no-install-recommends $BASE || echo "  [!] 部分包安装失败，继续"

# ---------- 3. 内核与设备树 ----------
echo ""
echo "[3] 安装内核编译依赖 + 设备树工具"
KERNEL_DEPS="libssl-dev libelf-dev libncurses-dev \
             device-tree-compiler \
             kmod cpio fakeroot \
             u-boot-tools"
$SUDO apt-get install -y --no-install-recommends $KERNEL_DEPS || echo "  [!] 部分包安装失败，继续"

# ---------- 4. rootfs 构建 ----------
echo ""
echo "[4] 安装 Debian rootfs 构建工具（debootstrap + QEMU 用户态模拟）"
ROOTFS_DEPS="debootstrap qemu-user-static binfmt-support \
             e2fsprogs dosfstools mtools kpartx \
             squashfs-tools android-sdk-libsparse-utils"
$SUDO apt-get install -y --no-install-recommends $ROOTFS_DEPS 2>/dev/null || {
  echo "  [!] android-sdk-libsparse-utils 不可用，单独装其余"
  $SUDO apt-get install -y --no-install-recommends debootstrap qemu-user-static binfmt-support \
    e2fsprogs dosfstools mtools kpartx squashfs-tools || true
}

# 注册 armhf 的 binfmt（用于在 x86 上 chroot armhf）
if [ -f /usr/bin/qemu-arm-static ]; then
  echo "  qemu-arm-static 已就位"
  $SUDO update-binfmts --enable qemu-arm 2>/dev/null || true
fi

# ---------- 5. Android 镜像工具 ----------
echo ""
echo "[5] 安装 Android 镜像处理工具"
mkdir -p "$WORKDIR/tools"
cd "$WORKDIR/tools" || exit 1

if [ ! -d mkbootimg_tools ]; then
  echo "  克隆 mkbootimg_tools（支持海思 dtb）"
  git clone --depth 1 https://github.com/teasiu/mkbootimg_tools.git 2>&1 | tail -2 || \
    echo "  [!] 克隆失败，可稍后手动执行"
else
  echo "  mkbootimg_tools 已存在"
fi

if [ ! -d android-mkbootimg ]; then
  echo "  克隆 android mkbootimg（备用工具）"
  git clone --depth 1 https://github.com/LineageOS/android_system_tools_mkbootimg.git android-mkbootimg 2>&1 | tail -2 || \
    echo "  [i] 备用工具克隆失败，不影响（mkbootimg_tools 已够用）"
else
  echo "  android-mkbootimg 已存在"
fi

# python2 兼容（老 SDK 脚本可能还在用 python2）
if ! command -v python2 >/dev/null 2>&1; then
  echo "  尝试安装 python2（老 SDK 脚本兼容）"
  $SUDO apt-get install -y --no-install-recommends python2 2>/dev/null && \
    echo "  python2 已装" || echo "  [i] 22.04 无 python2 包，遇到脚本报错时再处理"
fi

# ---------- 6. 工作目录 ----------
echo ""
echo "[6] 建立工作目录"
mkdir -p "$WORKDIR"/{sdk,images,rootfs,backup,logs}
cat <<EOF > "$WORKDIR/README.txt"
海思 TBx1-2e 移植工作目录
================================
sdk/      SDK 源码（1.1GB，单独 git clone）
images/   编译产物、打包出的 boot.img / recovery.img
rootfs/   Debian rootfs 构建目录
backup/   从盒子 dump 出来的原厂分区镜像（boot/recovery/dtb）
logs/     编译日志

常用：
  cd $WORKDIR/sdk/HiSTBLinuxV100R005C00SPC060-Hi3798MV320
  source ./env.sh
  cp configs/hi3798mv310/hi3798mv31dmg_hi3798mv310_cfg.mak cfg.mak
  make help
EOF
ls -1 "$WORKDIR"

# ---------- 7. 验证 ----------
echo ""
echo "[7] 验证工具链"
check() {
  if command -v "$1" >/dev/null 2>&1; then
    printf "  %-22s %s\n" "$1" "$(command -v "$1")"
  else
    printf "  %-22s %s\n" "$1" "缺失"
  fi
}
for t in gcc g++ make bison flex dtc mkimage cpio debootstrap git python3 qemu-arm-static; do
  check "$t"
done

echo ""
echo "  编译器版本："
gcc --version 2>/dev/null | head -1 | sed 's/^/    /'
dtc --version 2>/dev/null | sed 's/^/    dtc: /'

# ---------- 8. 下一步 ----------
cat <<EOF

==================================================
  完成。下一步手动操作（需要下载 1.1GB）：

  cd $WORKDIR/sdk
  git clone --depth 1 \\
    https://github.com/84896150/HiSTBLinuxV100R005C00SPC060-Hi3798MV320.git

  # 如果 GitHub 慢，先配代理或用镜像：
  # git config --global http.proxy http://127.0.0.1:7890

  克隆完成后：
  cd HiSTBLinuxV100R005C00SPC060-Hi3798MV320
  ls tools/linux/          # 看 SDK 自带的交叉工具链
  source ./env.sh
  cp configs/hi3798mv310/hi3798mv31dmg_hi3798mv310_cfg.mak cfg.mak
  make help

  注意：WSL2 里看不到 COM 串口和 USB 设备。
        串口调试（PuTTY）和 adb 都在 Windows 侧做，
        WSL2 只负责编译。

  日志：$LOG
==================================================
EOF
