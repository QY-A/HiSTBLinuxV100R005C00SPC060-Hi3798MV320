# TBx1-2e → Linux 服务器：总计划 (MASTER-PLAN)

> 设备：中国移动「移动高清盒子7」TBx1-2e
> SoC：海思 Hi3798MV320（**aarch32 / 32位 ARM**）
> 内存：DDR4-2666 2GB（双通道16bit×2，2层板）
> 存储：SK Hynix eMMC 7.31GiB（HS400ES 8bit 192MHz，型号"05S00"）
> 内核：原厂 Linux-4.9.118_hi3798mv320（aarch32）
> Bootloader：U-Boot 2022.07（HENAN 河南移动定制）→ ATF BL31 lts-v2.8.6
> SDK：HiHuanglong V100R009C01SPC023（黄龙线，非公开 HiSTBLinux）

---

## 路线总览（按风险/收益）

| 路线 | 做法 | 成功率 | 保留原系统 | Docker |
|------|------|--------|-----------|--------|
| **L1** 用户态寄生 | Android 上跑 armhf Debian（chroot/proot） | 95% | ✅ | ❌（受限） |
| **L2-a** 刷 recovery 双系统 | 改 recovery 的 boot.img ramdisk → switch_root 进 Debian | 70~85% | ✅（按住恢复键进Debian） | ⚠️（内核原厂） |
| **L3'** 换内核不换 bootloader | 用完整 SDK 编 linux-4.4.y + hi3798mv320.dts，替换 boot.img 内核 | 50~65% | ⚠️ | ✅（可自开CGROUPS/OVERLAY_FS） |
| **L3** 全栈移植 | 自家 U-Boot + 内核 | <5% | ❌ | ✅ |

**推荐路径**：先跑通 L1（保底可用）→ 采到实机 DTS → 做 L2-a 双系统 → 验证稳定后再 L3'。

---

## 关键依赖与当前状态

| 项目 | 状态 | 位置 |
|------|------|------|
| MSYS2 编译环境 | ✅ 就绪 | C:\msys64 |
| arm-none-eabi 交叉工具链 | ✅ 16.2.0 + binutils 2.47 | /ucrt64/bin |
| armhf rootfs (ubuntu-base 22.04) | ✅ 已下 25.64MB | C:\Users\34468\Downloads |
| hi3798mv320.dts | ✅ 32KB | tb1-2e-linux-server\hi3798mv320.dts |
| hi3798mv320_defconfig | ✅ 4561行 | sdk-files\ |
| 完整 SDK 内核树 (linux-4.4.y) | ⏳ 下载中 | src\HiSTB-SDK-full.tar.gz |
| 串口 TX 通道 | ❌ 不通（等新 CH340 模块） | — |

---

## 工具脚本清单 (tools/)

| 脚本 | 作用 |
|------|------|
| `check-kernel-tree.sh` | 校验内核树完整度（发现 teasiu 树是空壳） |
| `build-kernel.sh` | 编 aarch32 内核 zImage + dtb |
| `diff-dts.sh` | 对比实机 dump 的 DTS 与 SDK DTS |
| `deploy-rootfs.sh` | 定制 armhf rootfs（换源/用户/串口登录/SSH/打包） |
| `ONE-SHOT.ps1`（根目录） | 串口打通后一键采集/提权/dump DTS |

---

## 分阶段待办

### 阶段 0：环境（基本完成）
- [x] MSYS2 + arm-none-eabi 工具链
- [x] armhf rootfs
- [ ] 完整 SDK 内核树下载解压（进行中）
- [ ] 核验 linux-4.4.y 是否含 mach-hi3798mv2x 机器目录

### 阶段 1：串口打通（阻塞中）
- [ ] 新 CH340 模块到货，验证 VID:PID = 1A86:7523
- [ ] box-talk.ps1 确认能发命令
- [ ] ONE-SHOT.ps1 采集 + su 提权 + dump /sys/firmware/fdt → live.dtb
- [ ] diff-dts.sh 对比实机 DTS 与 SDK DTS（**决定 L2/L3' 可行性的关键**）

### 阶段 2：rootfs 制作
- [ ] deploy-rootfs.sh prepare（换源/用户/SSH/串口auto-login）
- [ ] deploy-rootfs.sh tarball（盒子侧解压，绕过 e2fsprogs）

### 阶段 3：L1 保底（用户态 Debian）
- [ ] 侧载 LinuxDeploy/APK 或 proot，导入 rootfs，起 sshd
- [ ] 验证 SSH 可登录、Docker(可选)、AList/qBittorrent

### 阶段 4：L2-a 双系统
- [ ] 编译内核（build-kernel.sh）
- [ ] mkbootimg 重打 recovery 的 boot.img（内核+ramdisk+dtb）
- [ ] fastboot 刷 recovery，按住恢复键进 Debian
- [ ] 保留原 boot 分区做回滚

### 阶段 5：L3' 换内核
- [ ] 用实机 live.dts 校正 SDK dts
- [ ] 编内核 + dtb，重打 boot.img
- [ ] 刷入验证，Docker/OVERLAY/CGROUP 验证

---

## 风险与回滚
- 全程**先备份**所有要动的分区（boot/recovery/整个 eMMC 的 printenv 输出）
- TTL 串口是最底层救砖通道（这也是为什么必须先打通串口）
- 刷机前手上有：原厂固件、分区表备份、U盘强刷包
