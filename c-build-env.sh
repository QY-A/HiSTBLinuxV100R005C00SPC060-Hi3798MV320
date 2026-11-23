#!/bin/bash
# ============================================================
# build-env.sh v2 —— 让 $(CROSS_COMPILE)gcc 命中 wrapper
# 关键：把名为 arm-none-eabi-gcc 的 wrapper 放到 PATH 最前，
#        且 wrapper 正确转录相对路径 .d 文件为 LF
# ============================================================
mkdir -p /c/kb/bin
export PATH="/c/kb/bin:/ucrt64/bin:/usr/bin:$PATH"
export ARCH=arm
export CROSS_COMPILE=arm-none-eabi-
export LC_ALL=C
export TMPDIR=/tmp TMP=/tmp TEMP=/tmp
