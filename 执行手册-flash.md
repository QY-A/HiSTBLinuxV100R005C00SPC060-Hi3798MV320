# TBx1-2e 改 Linux 服务器 — 执行手册（2026-11-22 13:04 状态）

## 当前进度
- 目标：原厂内核 4.9.118 + Debian(Ubuntu 22.04 armhf) rootfs 写在 eMMC 的 system 分区(p18)，U盘当数据盘挂 /mnt/usb。
- 已完成：内核路线验证（自编 4.4.35 放弃，原厂内核 bootm 已验证能进系统）；bootargs 确认 root=/dev/mmcblk0p18 init=/init；rootfs 写 p18 一次成功。
- 唯一遗留：修好的 rootfs 还没重传成功。上次失败是 U-Boot 的 setenv ipaddr 没生效（tftp 用默认 192.168.1.10 发 RRQ，服务器回包回不去）。
- 原厂 boot 分区 15MB 备份在手，随时可回滚 Android。

## ★已修复的镜像（这是关键）
- 路径：`C:\kb\tftproot\rootfs.ext4`，1GB
- MD5：`dabd63091ada9489789678571d06f883`
- 修复内容：
  1. `/init -> /sbin/init -> /lib/systemd/systemd` 软链确认存在
  2. 去掉 ext4 `metadata_csum`（4.9 内核不认）
  3. 去掉 ext4 `64bit` 特性（resize2fs -s，这是上次 `couldn't mount as ext3` 的真凶）
- features：`has_journal ext_attr resize_inode dir_index filetype extent flex_bg sparse_super large_file huge_file uninit_bg dir_nlink extra_isize`（无 64bit、无 metadata_csum）
- e2fsck clean；/init、systemd、bash、ld-linux-armhf、sshd_config 都在。

## 分区/块号（已验证）
- system p18：起始块 `0x6A000`(434176)，写 `0x200000`(2097152 块 = 1GB)
- bootargs 分区在 block `0x800`
- 原厂 bootm 配方（进系统用，非刷机）：`mmc read 0 0x8020000 0x10000 0x1000`(BL31必须) + `mmc read 0 0x1FFBFC0 0x38000 0x7800` + `mmc read 0 0x3FFBFC0 0x19000 0x3C` + `bootm 0x1FFBFC0 - 0x3FFC000`

## 网络（已恢复原状，不要再改）
- 电脑 WLAN：`192.168.10.17/24`，网关 `192.168.10.1`，ping 网关 OK
- 盒子插路由器（不是直连电脑），U-Boot 里设 `ipaddr 192.168.10.50` / `serverip 192.168.10.17`
- **不要改电脑 IP / 网关 / 加辅助 IP**（用户明确：一改网关就出问题，已废弃该方案）

## 脚本（C:\kb\bin\，纯 ASCII）
- `prep-and-flash.ps1`：准备（清残留+校网络+校镜像md5+起TFTP），不连盒子也能跑。已完成，全 OK。
- `flash-rootfs3.ps1`：**最终刷机脚本**。抢 fastboot#(300s Ctrl+C storm) → setenv 三条 → **printenv 回读验证 ipaddr/serverip 真的生效（最多重试3轮，不生效就中止不发 tftp）** → ping 网关确认 → tftp rootfs.ext4 → mmc write p18 → 确认 written:OK。日志 `C:\kb\flash3.log`。
- `clean-all.ps1`：杀所有残留串口/TFTP 脚本。
- `restore-net.ps1`：万一网络坏了，提权恢复 DHCP。
- TFTP 服务器：已在 :69 监听，root=`C:\kb\tftproot`，自研 RRQ+WRQ 状态机，blksize=1468。

## 下次执行流程（等能连盒子时）
1. 喊我，我先跑 `prep-and-flash.ps1` 确认准备状态（TFTP 在跑、md5 对、网络正常）。
2. 我起 `flash-rootfs3.ps1` 后台 job，等它打印 `GRABBED`。
3. **你断电再通电**（脚本 GRAB 窗口 300s，抓到 fastboot# 常在 120-175s）。
4. 脚本自动：验证 IP → ping → tftp 传 1GB（约 20 分钟，743KiB/s）→ mmc write（约 18 秒）→ 打印 FLASH SUCCESS。
5. 我确认 `C:\kb\flash3.log` 里有 `IP VERIFIED` + `TFTP_DONE` + `FLASH SUCCESS`。
6. 你断电重启盒子 → 应进 Debian（不是 Android）。串口应见 `VFS: Mounted root (ext4 filesystem)` + systemd 启动。
7. 验证：ssh 到盒子 22 端口 / 串口 `cat /proc/cmdline` 确认 root=/dev/mmcblk0p18。

## 关键防坑
- **IP 回读验证是本次核心改进**：上次 setenv 命令被 `<INTERRUPT>` 吞了导致 ipaddr 还是 192.168.1.10。flash3 脚本用 printenv 回读确认，不生效就重发，绝不带着错 IP 发 tftp。
- PowerShell 脚本必须纯 ASCII；SerialPort 用完整构造函数。
- 串口 COM3 = USB\VID_0843&PID_5740\FX2348N（旧模块，U-Boot 阶段 TX 稳）。
- tftp 传 1GB 期间别动网线/别断电。
- 失败可随时回滚：原厂 boot 分区备份在手。

## 最终目标
- 盒子跑 Debian Linux 服务器，rootfs 在 eMMC，openssh 已装（写盘后开 sshd 自启）。
- U盘（58.6GB，现 FAT32）挂 /mnt/usb 当数据盘。
- GitHub 上传：用户搁置。
