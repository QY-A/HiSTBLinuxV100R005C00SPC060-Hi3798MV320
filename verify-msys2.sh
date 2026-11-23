#!/bin/bash
echo "=== MSYS2 工具验证 ==="
for t in make gcc dtc cpio python git patch mke2fs mkfs.ext4 mkfs.vfat; do
    if command -v "$t" >/dev/null 2>&1; then
        echo "OK   $t -> $(command -v $t)"
    else
        echo "MISS $t"
    fi
done
echo
echo "=== 版本 ==="
make --version 2>/dev/null | head -1
gcc --version 2>/dev/null | head -1
dtc --version 2>&1 | head -1
echo
echo "=== 搜索 ext 文件系统相关包 ==="
pacman -Ss e2fs 2>/dev/null | head -6
echo "---"
pacman -Ss "mingw-w64.*e2fs" 2>/dev/null | head -6
echo "(空 = 仓库里没有)"
