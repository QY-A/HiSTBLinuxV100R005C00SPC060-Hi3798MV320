#!/bin/sh
# 开机自检: swap 独立分区必须是合法 swap，掉电损坏就自动 mkswap 重建再启用。
# 这样 U 盘/闪存异常掉电后 swap 坏了也能自愈，且不碰旁边的数据分区。
dev=${SWAP_DEV:-/dev/sda2}
[ -b "$dev" ] || exit 0
# 尝试直接 swapon；失败说明 swap 签名被掉电写花了，重建。
if swapon "$dev" 2>/dev/null; then
  echo "[swap-check] $dev OK, swapon done" >/dev/console
else
  echo "[swap-check] $dev swapon failed, rebuilding..." >/dev/console
  /opt/busybox mkswap "$dev" >/dev/null 2>&1 && chmod 660 "$dev" 2>/dev/null
  swapon "$dev" 2>/dev/null && echo "[swap-check] $dev rebuilt+swapon OK" >/dev/console
fi
