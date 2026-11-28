# 刷机与部署详细文档（Hi3798MV320 实战记录）

> 针对海思 Hi3798MV320 运营商 IPTV 盒子。操作有变砖风险，先备份再动手。
> 占位符：`TARGET_IP` `HOST_IP` `SERIAL_PORT` 按实际替换。

## 1. 前置：进 U-Boot 命令行

- 硬件：USB-TTL 串口（GND 接 GND，TX↔RX 交叉），波特率 **115200 8N1**。
- 盒子原厂 `bootdelay=0`，开机没有暂停窗口。做法：上电瞬间狂发 Ctrl+C（0x03）
  直到出现 `fastboot#`。脚本示例（PowerShell，COM 口按实际）：

```powershell
$p = New-Object System.IO.Ports.SerialPort("COM3",115200,[System.IO.Ports.Parity]::None,8,[System.IO.Ports.StopBits]::One)
$p.DtrEnable=$true; $p.RtsEnable=$true; $p.Open()
# 持续 20~180s 每 40ms 发 0x03，边发边读，读到 fastboot# 即停
```

## 2. 备份（强烈建议）

进 `fastboot#` 后，把原厂 boot 分区（含内核+ramdisk）读内存再经 TFTP 传回：

```
tftp 用 setenv 配好网络：
setenv ipaddr 192.168.1.50
setenv serverip 192.168.1.17      # HOST_IP，电脑起 TFTP
mmc read 0 0x10000000 0x38000 0x7800   # 读 boot 分区(60M) 到内存
tftpput 0x10000000 0xF00000 backup_boot.bin
```

同时 `printenv` 记录完整 `blkdevparts` 分区表，`mmc read` dtb 分区留 dtb。

## 3. 准备 Debian/Ubuntu armhf rootfs

在 x86 Linux（或 WSL）用 debootstrap / ubuntu-base 做 armhf rootfs：

- 装基础系统 + `ssh` + `systemd`（虽起不来但装无妨）+ 常用工具。
- 做软链：`ln -sf /sbin/init /init`（原厂内核 `init=/init` 会执行它）。
- 打成 ext4 镜像，**关键**：目标内核是 4.9，去掉高版本 ext4 特性，
  否则挂载报 `couldn't mount as ext3 due to feature incompatibilities`：
  `tune2fs -O ^metadata_csum,^64bit <img>`（先 `e2fsck -fy`）。

## 4. 写 rootfs 到 system 分区（p18）

```
# 在 fastboot#
setenv ipaddr 192.168.1.50
setenv serverip 192.168.1.17
tftp 0x10000000 rootfs.ext4          # 1GB rootfs 传内存
mmc write 0 0x10000000 0x6A000 0x200000   # 写 p18(起始块0x6A000, 写0x200000块=1GB)
```

> TFTP 很慢（停等协议，1GB 约 20 分钟）。可 `setenv tftpblocksize 8192` 提速到 3~4 分钟。

## 5. 启动验证

原厂 bootcmd 手动执行（注意 BL31 必须先读，否则 Warm Reset 循环）：

```
mmc read 0 0x8020000 0x10000 0x1000      # BL31/ATF（必须）
mmc read 0 0x1FFBFC0 0x38000 0x7800      # boot.img
mmc read 0 0x3FFBFC0 0x19000 0x3C        # dtb
bootm 0x1FFBFC0 - 0x3FFC000
```

看到 `Uncompressing Linux... done` 且进入 `/init`（我们的 init）即成功。
之后把 `box/init` 装成 `/init`，重启即全自动。

## 6. U 盘布局（数据 + 独立 swap）

```
# 例：59G U 盘 → sda1 数据(FAT32) + sda2 swap(4G, type 82)
printf "o\nn\np\n1\n32\n114491391\nn\np\n2\n114491392\n122879999\nt\n2\n82\nw\n" | /opt/busybox fdisk /dev/sda
/opt/busybox mkfs.vfat -F 32 -n USBDATA /dev/sda1
mkswap /dev/sda2 && swapon /dev/sda2
```

`/init` 每次开机 `mount /dev/sda1 /mnt/usb` + `sh /root/swap-check.sh`
（swap 坏了自动重建）。数据与 swap 物理隔离，掉电不互相影响。

## 7. 常见故障

| 现象 | 处理 |
|---|---|
| `Start Warm Reseting` 循环 | bootm 前漏了 `mmc read` BL31 到 0x8020000 |
| rootfs 挂不上 `feature incompatibilities` | tune2fs 去掉 metadata_csum/64bit |
| swap 掉电后没了 | `swap-check.sh` 应自动重建；手动 `mkswap /dev/sda2; swapon /dev/sda2` |
| 服务重启后不在了 | 确认 `/init` 用 setsid 起、定时器用 start-stop-daemon |
| 僵尸堆积 | 确认 PID1 是 `reaper.sh` |
