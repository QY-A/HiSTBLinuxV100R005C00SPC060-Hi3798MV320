#!/bin/bash
set -e
export DEBIAN_FRONTEND=noninteractive
echo "=== 1. 换清华源 (amd64) ==="
cat > /etc/apt/sources.list <<'SRC'
deb http://mirrors.tuna.tsinghua.edu.cn/ubuntu/ jammy main restricted universe multiverse
deb http://mirrors.tuna.tsinghua.edu.cn/ubuntu/ jammy-updates main restricted universe multiverse
deb http://mirrors.tuna.tsinghua.edu.cn/ubuntu/ jammy-backports main restricted universe multiverse
deb http://mirrors.tuna.tsinghua.edu.cn/ubuntu/ jammy-security main restricted universe multiverse
SRC
echo "=== 2. 建用户 You ==="
id You >/dev/null 2>&1 || useradd -m -s /bin/bash -G sudo You
echo 'You:you' | chpasswd
echo 'You ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/You
echo "=== 3. apt update + 装依赖 ==="
apt-get update -y
apt-get install -y --no-install-recommends \
  build-essential bison flex libssl-dev libncurses-dev bc kmod cpio \
  gcc-arm-linux-gnueabihf gcc-aarch64-linux-gnu \
  device-tree-compiler git wget curl unzip rsync \
  e2fsprogs mtools debootstrap qemu-user-static binfmt-support \
  python3 make
echo "=== 4. 版本确认 ==="
echo -n "arm gcc: "; arm-linux-gnueabihf-gcc --version | head -1
echo -n "aarch64 gcc: "; aarch64-linux-gnu-gcc --version | head -1
echo -n "dtc: "; dtc --version
echo -n "mke2fs: "; mke2fs -V 2>&1 | head -1
echo "=== DONE ==="
