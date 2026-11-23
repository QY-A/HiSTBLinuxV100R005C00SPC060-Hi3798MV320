#!/system/bin/sh
# ============================================================
#  recon-mv320.sh —— TBx1-2e / Hi3798MV320 适配可行性侦察
#
#  只读脚本，不改任何分区、不写任何系统路径。
#  目的：判断"保留海思内核 + 换 Linux 用户态"(L2) 能否成立，
#        以及"真正移植 mainline Linux"(L3) 是否还有可能。
#
#  用法（Windows / Linux 都行）：
#     adb push recon-mv320.sh /data/local/tmp/
#     adb shell "sh /data/local/tmp/recon-mv320.sh"
#     adb pull /data/local/tmp/mv320-recon.txt
#
#  需要先拿到 shell；有 root 才能读分区表细节。
# ============================================================

OUT=/data/local/tmp/mv320-recon.txt
: > "$OUT"

log() { echo "$@" | tee -a "$OUT"; }
sec() { log ""; log "==================== $* ===================="; }

# shellcheck disable=SC2086
sec "0. 基本信息"
log "date      : $(date)"
log "uname     : $(uname -a)"
log "whoami    : $(id)"
log "selinux   : $(getenforce 2>/dev/null)"
log "hardware  : $(getprop ro.hardware)"
log "board     : $(getprop ro.board.platform)"
log "product   : $(getprop ro.product.device) / $(getprop ro.product.model)"
log "build     : $(getprop ro.build.display.id)"
log "fingerprnt: $(getprop ro.build.fingerprint)"
log "abilist   : $(getprop ro.product.cpu.abilist)"
log "sdk       : $(getprop ro.build.version.sdk)"

sec "1. 内核命令行（看是否启用 AVB / dm-verity / 分区布局）"
log "cmdline   : $(cat /proc/cmdline)"
for p in ro.boot.verifiedbootstate ro.boot.veritymode ro.boot.flash.locked \
         ro.boot.vbmeta.device_state ro.boot.slot_suffix ro.boot.hardware \
         ro.secure ro.debuggable ro.adb.secure; do
  v=$(getprop "$p" 2>/dev/null)
  [ -n "$v" ] && log "  $p = $v"
done

sec "2. 内核配置（决定 L2 能否跑 systemd / Docker / overlayfs）"
if [ -f /proc/config.gz ]; then
  log "[/proc/config.gz 存在 —— 内核配置可读，这是好消息]"
  zcat /proc/config.gz > /data/local/tmp/kconfig.txt 2>/dev/null
  for k in CONFIG_OVERLAY_FS CONFIG_CGROUPS CONFIG_CGROUP_SCHED CONFIG_MEMCG \
           CONFIG_NAMESPACES CONFIG_USER_NS CONFIG_PID_NS CONFIG_NET_NS \
           CONFIG_EXT4_FS CONFIG_F2FS_FS CONFIG_VFAT_FS CONFIG_USB_STORAGE \
           CONFIG_DM_VERITY CONFIG_SECURITY_SELINUX CONFIG_DEFAULT_SECURITY \
           CONFIG_ARM64 CONFIG_LOCALVERSION CONFIG_VERSION_SIGNATURE \
           CONFIG_MODULES CONFIG_IKCONFIG CONFIG_SYSVIPC CONFIG_BINFMT_ELF \
           CONFIG_SWAP CONFIG_ZRAM CONFIG_BLK_DEV_LOOP; do
    val=$(grep -m1 "^$k=" /data/local/tmp/kconfig.txt 2>/dev/null)
    [ -n "$val" ] && log "  $val"
  done
  log "  --- 内核版本签名 ---"
  grep -E '^CONFIG_LOCALVERSION|^# Linux' /data/local/tmp/kconfig.txt 2>/dev/null | head -3 | tee -a "$OUT"
  NV=$(grep -c '=y\|=m' /data/local/tmp/kconfig.txt 2>/dev/null)
  log "  配置项总数: $NV"
  log "  [完整 config 已存到 /data/local/tmp/kconfig.txt，记得 pull]"
else
  log "[/proc/config.gz 不存在 —— 内核配置拿不到，L2 会盲目，L3 基本无望]"
  log "  尝试其他位置："
  ls -l /boot/config* /system/etc/*config* 2>/dev/null | tee -a "$OUT"
fi

sec "3. 分区表（找 boot / recovery / fastboot 分区，确认可写性）"
log "--- /proc/partitions ---"
cat /proc/partitions 2>/dev/null | tee -a "$OUT"
log ""
log "--- /dev/block/by-name ---"
ls -l /dev/block/by-name/ 2>/dev/null | tee -a "$OUT"
log ""
log "--- /proc/emmc 或 dumpsys 分区信息 ---"
cat /proc/emmc 2>/dev/null | tee -a "$OUT"
ls -l /dev/block/platform/ 2>/dev/null | tee -a "$OUT"

sec "4. boot / recovery 分区是否可读（决定能否 dump 出来分析）"
for part in boot recovery dtb dtbo bootargs fastboot vbmeta; do
  p="/dev/block/by-name/$part"
  if [ -e "$p" ]; then
    sz=$(blockdev --getsize64 "$p" 2>/dev/null)
    log "  $part -> $p  size=${sz:-?} bytes"
  fi
done

sec "4b. 实机设备树 dump（最关键 —— 拿来和 SDK 的 hi3798mv320.dts 做 diff）"
log "  内核版本  : $(uname -r)"
log "  必须与 SDK 的 linux-4.4.y 接近，差太远启动协议会不匹配"

DUMPED=0
if [ -f /sys/firmware/fdt ]; then
  if cat /sys/firmware/fdt > /data/local/tmp/live.dtb 2>/dev/null; then
    sz=$(ls -l /data/local/tmp/live.dtb 2>/dev/null | awk '{print $5}')
    log "  [ok] /sys/firmware/fdt -> /data/local/tmp/live.dtb (${sz:-?} bytes)"
    DUMPED=1
  fi
fi

if [ "$DUMPED" = "0" ] && [ -d /proc/device-tree ]; then
  log "  [ok] /proc/device-tree 存在，直接拷贝整个树"
  mkdir -p /data/local/tmp/devtree 2>/dev/null
  cp -r /proc/device-tree/* /data/local/tmp/devtree/ 2>/dev/null
  log "  -> /data/local/tmp/devtree/  ($(ls /data/local/tmp/devtree 2>/dev/null | wc -l) 个节点)"
  DUMPED=1
fi

if [ "$DUMPED" = "0" ]; then
  log "  [i] 上面两处都没有，改从分区取（需要 root）"
  for cand in dtb dtbo dt img; do
    if [ -e "/dev/block/by-name/$cand" ]; then
      log "  发现分区: /dev/block/by-name/$cand"
      dd if="/dev/block/by-name/$cand" of="/data/local/tmp/$cand.dtb" bs=1M 2>/dev/null && \
        log "  -> /data/local/tmp/$cand.dtb ($(ls -l /data/local/tmp/$cand.dtb | awk '{print $5}') bytes)"
    fi
  done
fi

log ""
log "  --- device-tree 里的板级标识（人工核对用）---"
for k in model compatible; do
  v=$(cat /proc/device-tree/$k 2>/dev/null | tr -d '\0')
  [ -n "$v" ] && log "  $k = $v"
done

sec "5. 存储与内存（8G eMMC 的真实余量）"
log "--- df ---"
df -h 2>/dev/null | tee -a "$OUT"
log "--- free ---"
free -m 2>/dev/null | tee -a "$OUT"
log "--- 挂载点 ---"
mount 2>/dev/null | grep -E 'ext4|f2fs|vfat|tmpfs /data' | tee -a "$OUT"

sec "6. data 分区是否加密（FBE/FDE 会让 L2 的 /data 方案失效）"
for p in ro.crypto.state ro.crypto.type ro.crypto.fde_algorithm \
         vold.decrypt ro.crypto.fbe_algorithm; do
  v=$(getprop "$p" 2>/dev/null)
  [ -n "$v" ] && log "  $p = $v"
done
log "  [state=encrypted + type=file 就是 FBE，ramdisk 阶段读不到 /data]"

sec "7. 驱动与模块（Debian 下网口/HDMI/USB 靠这些）"
log "--- /vendor/lib/modules ---"
ls /vendor/lib/modules 2>/dev/null | head -40 | tee -a "$OUT"
log "--- /system/lib/modules ---"
ls /system/lib/modules 2>/dev/null | head -20 | tee -a "$OUT"
log "--- 已加载模块 ---"
lsmod 2>/dev/null | head -40 | tee -a "$OUT"
log "--- 网卡 ---"
ip link 2>/dev/null | tee -a "$OUT"
log "--- 芯片信息 ---"
cat /proc/cpuinfo 2>/dev/null | head -30 | tee -a "$OUT"
dmesg 2>/dev/null | grep -iE 'machine|soc|hisi|3798|mv3' | head -20 | tee -a "$OUT"

sec "8. 工具链可用性（盒子自身上能不能做点事）"
for t in chroot mount busybox tar gzip curl wget dd; do
  if command -v "$t" >/dev/null 2>&1; then log "  $t : $(command -v $t)"; fi
done
log "--- toybox ---"
toybox 2>/dev/null | head -5 | tee -a "$OUT"

sec "9. 结论提示"
cat <<'EOF' | tee -a "$OUT"

如何读这份报告：

[A] /proc/config.gz 存在 + CONFIG_OVERLAY_FS=y + CONFIG_CGROUPS=y + CONFIG_USER_NS=y
    -> L2 可行，能跑 systemd + 甚至 Docker。这是最好的情况。

[B] /proc/config.gz 存在，但 OVERLAY_FS / CGROUP / USER_NS 缺
    -> L2 可行但功能受限：能 chroot 跑服务，Docker 无望。

[C] /proc/config.gz 不存在
    -> 内核配置黑盒。L2 只能靠试；L3（自己编译内核）需要先搞到源码，
       否则完全没有可能。

[D] ro.boot.verifiedbootstate=green + /dev/block/by-name/vbmeta 存在
    -> AVB 开启。改 boot.img 需要同时处理 vbmeta，否则不启动。
       优先考虑"刷 recovery 分区"做双系统，而不是动 boot。

[E] ro.crypto.type=file
    -> /data 是 FBE 加密，ramdisk 阶段不可读。
       L2 的 rootfs 必须放 U 盘 ext4，不能放 /data。

关键待 pull 的文件：
    /data/local/tmp/kconfig.txt        <- 内核配置，L2/L3 都靠它
    /data/local/tmp/mv320-recon.txt    <- 本报告

EOF

log ""
log "===== 完成。请执行： adb pull /data/local/tmp/mv320-recon.txt ====="
log "===== 以及：       adb pull /data/local/tmp/kconfig.txt   ====="
