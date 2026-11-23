#!/bin/bash
source /c/kb/bin/build-env.sh
cd /c/kb/kbuild || exit 1
echo "ARCH=[$ARCH] CROSS=[$CROSS_COMPILE]"
echo "=== rm .config ==="
rm -f .config
echo "=== make hi3798mv320_defconfig ==="
make hi3798mv320_defconfig
echo "EXIT=$?"
echo "=== .config ARCH_DEFCONFIG ==="
grep CONFIG_ARCH_DEFCONFIG .config 2>&1 || echo "NO .config"
echo "=== HI3798 ==="
grep -E "ARCH_HI3798MV320|MACH_HI3798MV320" .config 2>&1 || echo "none"
echo "=== 行数 ==="
wc -l .config 2>&1
