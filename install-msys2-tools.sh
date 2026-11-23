#!/bin/bash
# MSYS2 工具链安装 v2 —— 去掉不存在的 e2fsprogs
export MSYSTEM=MINGW64
export PATH=/mingw64/bin:/usr/bin:$PATH

echo "[1] 同步数据库"
pacman -Sy --noconfirm 2>&1 | tail -3

echo ""
echo "[2] 搜索 e2fsprogs 的所有可能包名"
pacman -Ss e2fsprogs 2>/dev/null | head -10
echo "--- 搜 mke2fs / ext4 ---"
pacman -Ss "mke2fs|mkfs" 2>/dev/null | head -10

echo ""
echo "[3] 安装基础工具"
pacman -S --noconfirm --needed \
    make gcc binutils \
    cpio tar gzip xz zstd bzip2 \
    dtc \
    python git diffutils patch 2>&1 | tail -20

echo ""
echo "[4] 验证"
for t in make gcc dtc cpio python git patch; do
    if command -v "$t" >/dev/null 2>&1; then
        printf "  OK   %-8s %s\n" "$t" "$(command -v $t)"
    else
        printf "  MISS %-8s\n" "$t"
    fi
done

echo ""
echo "--- 版本 ---"
make --version 2>/dev/null | head -1 | sed 's/^/  /'
gcc --version 2>/dev/null | head -1 | sed 's/^/  /'
dtc --version 2>&1 | head -1 | sed 's/^/  /'
python --version 2>&1 | sed 's/^/  /'
