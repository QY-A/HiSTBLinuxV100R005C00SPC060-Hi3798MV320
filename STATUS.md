# 当前状态（2026-11-20 23:30）

## 一、已经就绪的

### 编译工具链（MSYS2，装在 `C:\msys64`）

| 工具 | 版本 | 用途 |
|---|---|---|
| make | 4.4.1 | 构建 |
| gcc | 16.2.0 | 编译 dtb / 小工具 |
| dtc | 1.8.1 | **设备树编译/反编译**（对比实机 DTS 必需） |
| cpio | 2.15 | 打包 ramdisk |
| python | 3.14.10 | 脚本 |
| git | 2.56.1 | 拉代码 |
| patch | 2.8.1 | 打补丁 |

已换清华源，`pacman` 可用。入口：`C:\msys64\msys2_shell.cmd`

### 已下载的文件

| 文件 | 大小 | 用途 |
|---|---|---|
| `Downloads\ubuntu-base-22.04.5-base-armhf.tar.gz` | **25.64 MB** | **盒子用**（32 位 ARM rootfs） |
| `Downloads\ubuntu-base-22.04.5-base-amd64.tar.gz` | 28.45 MB | WSL 用（x86_64） |
| `tbx1-2e-linux-server\hi3798mv320.dts` | 32 KB | MV320 设备树（1237 行） |
| `tbx1-2e-linux-server\sdk-files\*.defconfig` | 116 KB | 内核配置（含 `CGROUPS` / `OVERLAY_FS`） |
| `tbx1-2e-linux-server\tools\mkbootimg_tools-master\` | 4 MB | 海思 dtb 打包工具 |
| `tbx1-2e-linux-server\platform-tools\` | 8 MB | adb 37.0.3 |

### 脚本（全部已验证语法/实测）

| 脚本 | 作用 |
|---|---|
| `ADMIN-enable-wsl.ps1` | **已成功执行**，WSL 功能真正启用了（DISM exit=0） |
| `04-import-ubuntu-mirror.ps1` | 导入 Ubuntu 到 WSL（等 WSL 运行时） |
| `05-auto-setup.ps1` | 重启后自动完成配置 |
| `02-setup-build-env.sh` | Ubuntu 内装编译依赖 |
| `recon-mv320.sh` | 盒子硬件侦察（含 dump DTS） |
| `serial-monitor.ps1` | TTL 串口监视（免装 PuTTY） |
| `find-box.ps1` | 局域网找盒子（按 MAC） |
| `windows-adb-setup.ps1` | adb 探路 |

---

## 二、卡住的两个点

### 卡点 1：WSL 缺运行时包

**现状**：
- WSL 功能已真正启用（这次是真的，DISM exit=0，State=Enabled）
- 但 `LxssManager` 服务和 DLL **不存在**
- Build 26300 已把 WSL 从系统组件迁到独立包

**需要的**：WSL 3.0.5 运行时
- MSI：350.8 MB
- 全部官方渠道（GitHub / 微软 CDN / winget）实测 **0.02~0.13 MB/s**
- 国内镜像站（清华/中科大/阿里/华为/腾讯）**都没有**

**正在做**：后台 curl 持续重试下载 SDK 时，WSL 包还没开始下

**三个可选方案**：
1. 挂着慢速下（350MB @ 0.13MB/s ≈ 45 分钟，不稳定会断，断了要重来）
2. 用手机热点 / 换个网络环境下
3. **暂时不用 WSL** —— 见下面「卡点 2」的说明，L2 路径可以在 MSYS2 + 盒子上完成

### 卡点 2：没有 `mke2fs`（创建 ext4 镜像）

MSYS2 仓库里**确实没有** e2fsprogs。

**三个替代方案**：

| 方案 | 做法 | 评价 |
|---|---|---|
| **A. 在盒子上做** | `adb shell` 进去用 toybox 的 `mkfs.ext4` 创建 img，再解压 rootfs | **推荐**，盒子自己就是 Linux |
| **B. 用 Cygwin** | 装 Cygwin 的 e2fsprogs | 可行，但多一套环境 |
| **C. 第三方静态 exe** | 找 e2fsprogs 的 Windows 静态构建 | 来源需谨慎 |

> 注意：**L2 路径不需要编译内核**，所以 MSYS2 现有工具（dtc/cpio/mkbootimg）已经能覆盖 90%。

---

## 三、进行中的后台任务

| 任务 | 进度 |
|---|---|
| 海思 SDK（1.1 GB） | 23 MB / 1180 MB（GitHub 极慢，带 50 次重试） |

这个不阻塞主流程，只是 L3' 的储备。

---

## 四、明天/下次继续时的顺序

```
1. 决定 WSL 怎么办
   ├─ 能换个快网络 → 下 350MB MSI，一劳永逸
   └─ 不方便 → 跳过 WSL，走 MSYS2 + 盒子路线

2. 解决 mke2fs
   └─ 等盒子有 adb shell 后，在盒子上创建 ext4（方案 A）

3. 等硬件到货（USB-TTL / U盘）
   └─ 按 CONNECT.md 的 8 项清单走

4. 盒子到手第一件事
   └─ TTL 接上，跑 recon-mv320.sh，dump 出实机 DTS
      然后 dtc 反编译，和 hi3798mv320.dts 做 diff
```

---

## 五、一句话总结

**软件侧的准备工作已经做到不能做为止**：工具链、两个架构的 rootfs、DTS、defconfig、全套脚本、排障手册都齐了。

剩下的全靠两件外部条件：
1. WSL 运行时（350MB，取决于网络）
2. 盒子能不能接上（取决于你买的 USB-TTL）

**这两件都不是写代码能解决的。**
