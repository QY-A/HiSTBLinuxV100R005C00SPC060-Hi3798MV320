#!/bin/bash
# 在 WSL 里把 rootfs 的 /init 从 systemd 软链改成轻量 init 脚本
set -e
M=/mnt/rfs
IMG=/root/rootfs.ext4
umount "$M" 2>/dev/null || true
mount -o loop "$IMG" "$M"

echo "=== 备份原 init 链 ==="
ls -l "$M/init" "$M/sbin/init"
rm -f "$M/init.original"
cp -a "$M/init" "$M/init.original"   # 保存软链 (-> /sbin/init)

echo "=== 写轻量 /init ==="
rm -f "$M/init"
cat > "$M/init" <<'INITEOF'
#!/bin/sh
# Lightweight init for Hi3798MV320 — no systemd, no devtmpfs dependency
echo "=== LITE INIT: start ===" > /dev/console 2>&1

# 1) 建静态设备节点 (内核无 devtmpfs 时 /dev 是空的)
mknod -m 666 /dev/null    c 1 3   2>/dev/null
mknod -m 666 /dev/zero    c 1 5   2>/dev/null
mknod -m 666 /dev/tty     c 5 0   2>/dev/null
mknod -m 600 /dev/console c 5 1   2>/dev/null
mknod -m 666 /dev/urandom c 1 9   2>/dev/null
mknod -m 666 /dev/random  c 1 8   2>/dev/null
mknod -m 666 /dev/ptmx    c 5 2   2>/dev/null
mknod -m 660 /dev/tty0    c 4 0   2>/dev/null
mknod -m 660 /dev/tty1    c 4 1   2>/dev/null
mknod -m 666 /dev/full    c 1 7   2>/dev/null
mkdir -p /dev/pts /dev/shm /run /var/run /tmp

# 2) 挂载基本文件系统 (不挂 devtmpfs)
mount -t proc  proc  /proc        2>/dev/null
mount -t sysfs sysfs /sys         2>/dev/null
mount -t devpts devpts /dev/pts   2>/dev/null
mount -t tmpfs tmpfs   /tmp       2>/dev/null
mount -t tmpfs tmpfs   /run       2>/dev/null

# 3) 基本环境
hostname tbx1-2e                  2>/dev/null
mkdir -p /run/sshd
if [ ! -f /etc/ssh/ssh_host_rsa_key ]; then
  /usr/bin/ssh-keygen -A          2>/dev/null
fi

# 4) 网络 (静态 IP，盒子插路由器)
/bin/ip addr add 192.168.10.50/24 dev eth0  2>/dev/null
/bin/ip link set eth0 up                     2>/dev/null
/bin/ip route add default via 192.168.10.1   2>/dev/null

# 5) 起 sshd
/usr/sbin/sshd                    2>/dev/null && echo "=== LITE INIT: sshd UP ===" > /dev/console 2>&1

echo "=== LITE INIT: READY (shell on console) ===" > /dev/console 2>&1
exec /bin/sh
INITEOF
chmod +x "$M/init"

echo "=== 校验 ==="
ls -l "$M/init" "$M/init.original"
head -3 "$M/init"
sync
umount "$M"
e2fsck -fy "$IMG" | tail -5
echo "=== MD5 ==="
md5sum "$IMG"
echo "=== DONE ==="
