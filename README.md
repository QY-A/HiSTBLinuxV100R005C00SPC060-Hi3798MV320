# HiSTBLinuxV100R005C00SPC060-Hi3798MV320

> 把中国移动「移动高清盒子7」（型号 **TBx1-2e**，海思 **Hi3798MV320**，Android 9.0，2GB RAM + 8GB eMMC）
> 改造成**开机即用的原生 Linux 服务器**的完整实战记录与可复现脚本。

**结果（已实测达成）：**

| 项目 | 状态 |
|---|---|
| 原生 Linux | Ubuntu 22.04.5 LTS / armv7l，跑在原厂 4.9.118 内核上 |
| SSH | 免密登录 + root 密码登录，22 端口常开 |
| 持久会话 | screen（`screen -dmS server`），断线重连不丢 |
| 开机自愈 | 时间（2018→2026）、DNS、screen、sshd 断电重启后自动恢复 |
| IP | 192.168.10.50/24（轻量 init 静态配置） |
| 回滚 | 原厂 boot 分区 15MB 备份在手，可随时刷回 Android |

---

## 一、这台盒子能不能刷 Linux？

海思 HiSTB（Hi3798M 系列）是封闭生态：无公开 U-Boot 移植、无 mainline DTB、Secure Boot 私有、分区表私有。
主流盒子 Linux 项目（ophub/armbian、openwrt_packit）**只覆盖 Amlogic / Rockchip / Allwinner**，海思一家都没有。
MV320 又是 2024 年后的新片，社区零适配。

**但路是走通了**，核心思路是三条：

1. **不换内核**：自编 4.4.35 内核与海思 ATF/HHEE 交棒不兼容（实测卡 `HHEE-NOTI`），放弃。改用**原厂 4.9.118 内核**。
2. **换 rootfs**：原厂 bootargs 固定 `root=/dev/mmcblk0p18 init=/init`。把 Ubuntu armhf rootfs 直接写进 **system 分区 p18**。
3. **轻量 init 绕开 systemd**：原厂 Android 内核没编 `CONFIG_DEVTMPFS`（用 ueventd），systemd 强依赖 devtmpfs → `Failed to mount devtmpfs at /dev` → `Freezing execution`。
   用自写 `/init` 脚本手动 `mknod` 建静态设备节点 + 配网 + 起 sshd，彻底绕开 systemd。

## 二、关键坑与解法（都踩过）

| 坑 | 现象 | 解法 |
|---|---|---|
| Warm Reset 循环 | bootm 后 `Start Warm Reseting` 反复 | bootm 前必须先 `mmc read 0 0x8020000 0x10000 0x1000` 把 BL31/ATF 读进内存 |
| U-Boot USB 崩溃 | `fatls usb 0` 触发 xhci `abort_td()` 整机复位 | 放弃 U 盘刷机，走 TFTP 网刷 |
| ext4 64bit 不兼容 | `couldn't mount as ext3` | `resize2fs -s` 去掉 64bit / metadata_csum |
| systemd 起不来 | `Failed to mount devtmpfs` + `Freezing execution` | 换轻量 `/init`，静态建节点，不用 systemd |
| 串口首字符丢失 | `setenv` 发成 `etenv` | 发命令前先发裸 CR 唤醒 + 150ms + Drain |
| 串口命令串扰 | `Unknown command '8.10ftp'` | Cmd 函数读回 `fastboot#` 提示符才发下一条，不用固定延时 |
| ICMP 不通 | 盒子 ping 电脑不通 | 开 Windows 防火墙 `FPS-ICMP4-ERQ-In` 入站规则 |
| sshd 起后立刻消失 | RC=0 但进程没了 | `setsid /usr/sbin/sshd -D >/dev/null 2>&1 < /dev/null &` 脱离终端 |
| MSYS ssh.exe 无输出 | 工具链问题 | 用 Windows 原生 `C:\Windows\System32\OpenSSH\ssh.exe` |

## 三、目录结构

```
.
├── README.md                 本文件
├── BOOT-SUCCESS.md           原厂内核手动 bootm 成功配方（逐条命令）
├── 完成状态-2026-11-23.md     最终交付状态
├── 执行手册-flash.md          刷机参数/步骤/防坑
├── 今日成果-2026-11-21.md     关键突破记录
├── CONNECT.md / TTL-CONNECT.md   串口接线与连接
├── L2-and-L3.md / L3-sdk-verification.md  适配层次与 SDK 验证
├── TROUBLESHOOTING.md        排错大全
├── 01~05-*.ps1/.sh            WSL + 构建环境 + rootfs 准备
├── hi3798mv320.dts / .dtb     设备树
├── sdk-files/                 关键 defconfig 与 Makefile 片段
├── scripts/                   刷机/启动/配置核心脚本
│   ├── flash-rootfs5.ps1      抢 fastboot + TFTP 传 1GB + mmc write p18
│   ├── finish-write.ps1       补写 p18（修裸 CR 触发重复 tftp）
│   ├── make-lite-init.sh      制作轻量 init 的 rootfs 镜像
│   ├── tftp_server.py         RRQ+WRQ 宽松状态机 TFTP 服务器
│   └── shell-*.ps1            串口进系统后配置 sshd/密码
└── board/                     芯片特写与备注
```

## 四、复现主流程（浓缩）

1. **接线**：USB-TTL（GND-GND / TXD-RX / RXD-TX），串口 115200。抢 `fastboot#`（狂发 Ctrl+C）。
2. **配网**：U-Boot 里 `setenv ipaddr 192.168.10.50` / `serverip 192.168.10.17`，开 Windows ICMP 入站规则。
3. **起 TFTP**：`scripts/start-tftp-detached.ps1`，把 rootfs.ext4 放进 tftproot。
4. **刷机**：`scripts/flash-rootfs5.ps1` → `tftp 0x10000000 rootfs.ext4` → `mmc write 0 0x10000000 0x6A000 0x200000`（p18）。
5. **启动**：断电重启，原厂 bootargs 自动 `root=/dev/mmcblk0p18 init=/init` → 轻量 init 配网起 sshd。
6. **登录**：`ssh root@192.168.10.50`（密码 `you` 或免密 key）。

## 五、免责与背景

这是一个**个人折腾记录**，脚本针对特定设备（TBx1-2e / Hi3798MV320）和特定环境（Windows + WSL2）编写，
参考前请理解每条命令的含义。原厂固件与 SDK 版权归相关厂商所有，本仓库不含任何厂商二进制固件。

机顶盒铭牌与芯片特写见 `board/`。
