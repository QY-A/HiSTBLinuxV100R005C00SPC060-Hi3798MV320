#!/bin/bash
set -x
MNT=/tmp/rfschk
mkdir -p $MNT
mount -o loop /mnt/c/kb/tftproot/rootfs.ext4 $MNT 2>&1
echo "=== /init chain ==="
ls -la $MNT/init $MNT/sbin/init 2>&1
readlink -f $MNT/init 2>&1
echo "=== systemd binary ==="
ls -la $MNT/lib/systemd/systemd $MNT/usr/lib/systemd/systemd 2>&1
echo "=== /bin/sh ==="
ls -la $MNT/bin/sh $MNT/bin/busybox 2>&1
echo "=== /dev ==="
ls -la $MNT/dev 2>&1 | head -10
echo "=== superblock features ==="
tune2fs -l /mnt/c/kb/tftproot/rootfs.ext4 2>/dev/null | grep -iE 'features|state|inodes|block count|magic'
echo "=== fstab ==="
cat $MNT/etc/fstab 2>&1
umount $MNT 2>&1
