# SDK 核实报告：HiSTBLinux V100R005C00SPC060 + Hi3798MV320

> 对 https://github.com/84896150/HiSTBLinuxV100R005C00SPC060-Hi3798MV320 的逐项核实。
> 结论：**不是标题党，里面真有 MV320 的移植**。我上一轮说"L3 前提不在我们手里"，这句话要改。

---

## 一、仓库身份

| 项 | 值 |
|---|---|
| 完整名 | `84896150/HiSTBLinuxV100R005C00SPC060-Hi3798MV320` |
| 体积 | **1.1 GB**（GitHub 只统计到 53924 个文件就截断了，实际更多） |
| 主语言 | C |
| 创建 | 2026-11-03 03:13 UTC |
| 最后一次提交 | 2026-11-03 05:44 UTC |
| Star / Fork | 0 / 0（很新，几乎没人知道） |
| 上游 | 从 `HiSTBLinuxV100R005C00SPC060` 派生（海思官方 STB Linux SDK 的公开发布版） |

同作者还在批量做同类仓库：`...SPC060-Hi3798MV310`（2026-10-23）、`...SPC070-HG680-KA`（2026-10-27）。GitHub 上 `HiSTBLinux` 相关仓库共 24 个。

---

## 二、决定性证据：那次提交是真的

HEAD commit `f2b2403`：

```
feat(hi3798mv320): Port to Hi3798MV320, fix GCC 12 compat, and enable single-system DEVTMPFS
2026-11-03T05:44:04Z    +5803 / -3    6 个文件
```

| 状态 | 文件 | 规模 | 意义 |
|---|---|---|---|
| **added** | `source/kernel/linux-4.4.y/arch/arm/boot/dts/hi3798mv320.dts` | **+1236 行** | **MV320 的完整设备树** |
| **added** | `source/kernel/linux-4.4.y/arch/arm/configs/hi3798mv320_defconfig` | **+4561 行** | **MV320 的内核配置** |
| modified | `arch/arm/Makefile`、`arch/arm/boot/dts/Makefile` | +3 | 注册新板子 |
| modified | `arch/arm/include/asm/uaccess.h` | +2/-1 | GCC 12 编译兼容 |
| modified | `net/ipv6/ip6_vti.c` | +1/-1 | 同上 |

我把 DTS 全文下载下来了（`hi3798mv320.dts`，32 KB，1237 行），开头是：

```dts
/dts-v1/;

/ {
	compatible = "hi3798mv310-series";
	model = "Hivendor";
	interrupt-parent = <0x01>;
	#address-cells = <0x01>;
	#size-cells = <0x01>;
	...
```

关键节点：

```dts
emmc = "/soc/himciv200.MMC@f9830000";
eth_phy0 = "/soc/ethernet@f9840000/ethernet_phy@0";
...
ethernet@f9840000 {
	phy-mode = "mii";
	internal-phy;
	phy-handle = <0x12>;
	...
};
```

---

## 三、三处必须修正的认知

### 修正 1：架构是 **32 位**，不是 64 位

DTS 和 defconfig 都在 **`arch/arm/`** 下，不是 `arch/arm64/`。

> **Hi3798MV320 虽然 CPU 是四核 Cortex-A55（64 位架构），但海思的 STB SDK 用的是 32 位内核（ARMv7 / AArch32）。**

这意味着：

- 我上一轮让你准备 **arm64** 的 Debian rootfs —— **方向错了，要用 armhf（armv7）**
- `linuxdeploy-bootstrap.sh` 里的 `arm64` 分支要改成 `armhf`
- 32 位用户态在 2GB 内存的盒子上反而更省内存，不算坏事
- 性能上限受 AArch32 限制（A55 跑 32 位大概损失 10~20% 的单核峰值）

**先决条件**：跑一次 `recon-mv320.sh` 看 `ro.product.cpu.abilist`。如果实机是 `arm64-v8a` 优先，说明原厂跑的是 64 位系统，那 SDK 的 32 位内核 DTS 需要重新评估。这一点必须实测，不能靠猜。

### 修正 2：`compatible = "hi3798mv310-series"`

海思把 **MV320 归在 mv310 系列**里。硬件 IP 是同代的，所以：

- SDK 的 `fastboot/drivers/ddr/hi3798mv310/`（DDR 训练）、`himciv300_hi3798mv310.c`（eMMC）、`hisfv300/sys-hi3798mv310.c`（网口）**对 MV320 是可参考的**
- 作者改 DTS 的方式就是"从 mv310 改过来"

### 修正 3：SDK 补全了哪些、还缺哪些

| 层级 | 内容 | 状态 |
|---|---|---|
| **内核** | `linux-4.4.y` 源码 + `hi3798mv320.dts` + `hi3798mv320_defconfig` | ✅ **齐了** |
| **ATF** | `source/kernel/arm-trusted-firmware`（ARM Trusted Firmware，BL31） | ✅ 源码在 |
| **bootloader** | `source/boot/fastboot`（fastboot / miniboot / product / sysreg） | ✅ 源码在，但**只有 mv310 的板级适配** |
| **板级配置** | `configs/hi3798mv320/`（`emmc_partitions.xml`、`emmc_bootargs.txt`、prebuilts） | ❌ **没有**（`configs/` 最高到 `hi3798mv310`） |
| **bootloader 板级头** | `fastboot/include/configs/hi3798mv320.h` | ❌ 没有 |
| **DDR 训练** | `fastboot/drivers/ddr/hi3798mv320/` | ❌ 没有（只有 mv310） |
| **烧录工具** | `tools/windows`（HiTool）、`tools/linux` | ✅ 在 |

**这个缺口恰恰不是障碍，反而是最省事的路径。**

---

## 四、路线升级：L3' —— 换内核，不动 bootloader

原本 L3 的难点是"要造 bootloader（DDR 训练、时钟、pinmux）"。现在换个思路：

> **原厂 bootloader 本来就能启动这台机器。它已经把 DDR 调好、把时钟配好、把你机器上的 eMMC 认出来。为什么要重造？**

```
原厂 fastboot（不动）
   │  它只做三件事：初始化 DDR/时钟 → 读 boot 分区 → 跳转执行 kernel
   │
   ▼
你新编译的 kernel（SDK 的 linux-4.4.y + hi3798mv320.dts + defconfig）
   │
   ▼
Linux rootfs（armhf Debian，放 U 盘）
```

这就是 **L3'**：不碰 bootloader 和分区表，只把 `kernel` 换成自己编译的版本。

### 为什么这条路比 L2 更强

| | L2（换 ramdisk） | L3'（换内核） |
|---|---|---|
| 用什么内核 | 原厂 Android 内核 | 自己编译的 Linux 4.4 |
| 内核配置 | 黑盒，cgroup/overlayfs 被裁掉 | 自己开，想开什么开什么 |
| systemd | 常起不来 | 正常 |
| Docker | 基本无望 | `CONFIG_CGROUP_*` + `OVERLAY_FS` 自己打开，**有戏** |
| 驱动 | 原厂全有 | 靠 DTS，需要逐项验证 |
| 风险 | 低（ramdisk 改坏好恢复） | 中（内核起不来就是黑屏，靠双系统保命） |

**结论：先做 L2 打通链路，再做 L3' 换内核。两步都用 recovery 双系统，随时能切回 Android。**

---

## 五、L3' 的执行步骤

### 步骤 0：采集实机信息（必须先做，否则全是猜）

```powershell
adb push .\tbx1-2e-linux-server\recon-mv320.sh /data/local/tmp/
adb shell "sh /data/local/tmp/recon-mv320.sh"
adb pull /data/local/tmp/mv320-recon.txt
adb pull /data/local/tmp/kconfig.txt
```

**另外还要 dump 实机 DTS** —— 这是比对 SDK 里那份 `hi3798mv320.dts` 的唯一依据：

```sh
# 运行时设备树，直接可读，不需要 root
cat /sys/firmware/fdt > /data/local/tmp/live.dtb
# 或从分区取（有 root）
dd if=/dev/block/by-name/dtb of=/data/local/tmp/dtb.img
```

拉回电脑后反编译：

```bash
apt install device-tree-compiler
dtc -I dtb -O dts -o live.dts live.dtb
diff -u hi3798mv320.dts live.dts | head -100
```

**重点比对**：`eth_phy` 的 `phy_fixup_id`、eMMC 节点、`memory` 大小、GPIO（LED/IR/按键）、`stdout-path`（串口）。这些是 TBx1-2e 与参考板 `Hivendor` 的差异点。

### 步骤 1：搭编译环境

海思 SDK 是 2019 年的代码，**必须用老工具链**：

```bash
# SDK 自带工具链一般在 tools/linux 下，先看有没有
ls tools/linux/

# 如果需要自己拿：Linaro GCC 7.5 / 6.5 的 arm-linux-gnueabihf 比较稳
# 作者那次提交就是为了修 GCC 12 的兼容性，说明现代 gcc 也能编（但坑多）
```

```bash
cd HiSTBLinuxV100R005C00SPC060-Hi3798MV320
source ./env.sh
cp configs/hi3798mv310/hi3798mv31dmg_hi3798mv310_cfg.mak cfg.mak
# 注意：这里借的是 mv310 的板级配置（因为 mv320 的没有）
make help          # 看可用 target
make kernel -j4    # 先只编内核，验证工具链
```

产物应该在 `out/` 或 `$out_dir/image/` 下，找 `kernel` 或 `uImage`。

### 步骤 2：打包成可刷的 boot 镜像

不要用 SDK 的 `make boot`（那会连带编 bootloader，而 bootloader 缺 mv320 配置，编出来刷上去就黑屏）。

**只取内核，自己打包**：

```bash
# 用 mkbootimg 或海思的 mkbootimg_tools（teasiu 那个支持 dtb）
./mkbootimg_tools/mkboot kernel_out/ new-boot/   # 参考原厂 boot.img 的参数
# 或直接复用原厂 boot.img 的 header，只替换 kernel 段
```

**最稳的做法**：拿原厂 `boot.img` 当模板，只替换其中的 kernel 二进制，ramdisk 用 L2 那个 `switch_root` 脚本。这样 `bootargs`、`dtb`、页大小全部沿用原厂值，兼容性最好。

### 步骤 3：刷到 `recovery` 分区（双系统，保命）

```sh
adb push new-recovery.img /data/local/tmp/
adb shell "su -c 'dd if=/data/local/tmp/new-recovery.img of=/dev/block/by-name/recovery'"
```

正常开机 → 原 Android（IPTV 照用）
按恢复键开机 → 新内核 + Debian

失败就 `dd` 回原厂 `recovery.img`，30 秒恢复。

### 步骤 4：rootfs 用 **armhf**

```bash
debootstrap --arch=armhf --foreign bookworm /mnt/rootfs https://mirrors.tuna.tsinghua.edu.cn/debian/
```

（上一轮文档里写的 `arm64` 按修正 1 改掉）

---

## 六、必须先验证的三件事

| # | 待验证 | 怎么验 | 不通过会怎样 |
|---|---|---|---|
| 1 | 实机内核是不是 4.4.x | `uname -r`（侦察脚本第 0 节） | 版本差太多，SDK 内核与 bootloader 的启动协议可能对不上，起不来 |
| 2 | 实机 ABI 是 armhf 还是 arm64 | `getprop ro.product.cpu.abilist` | 决定 rootfs 用哪个架构 |
| 3 | 实机 DTS 与 SDK 版的差异 | dump `/sys/firmware/fdt` + `dtc` 反编译 + diff | 网口不通、eMMC 认不到、串口没输出 |

这三项拿到，才能判断 L3' 的实际成功率。**目前我的估计是 50~65%**——比 L2 低，但比上一轮说的"<5%"高出一个数量级。

---

## 七、诚实的话

我上一轮说「L3 的前提不在我们手里」，那时候真实情况是：公开资料里确实找不到 MV320。现在你把那个仓库甩过来，前提到位了一大半——**DTS 和 defconfig 是别人无偿写好的**，这是最难的部分之一。

剩下的是**没有的**：

- 板级分区表（`configs/hi3798mv320/`）—— 这个可以从你实机上读出来，`/proc/partitions` + `/dev/block/by-name/` 就是答案
- DDR 训练参数 —— **不需要**，因为你沿用原厂 bootloader
- bootloader 板级头文件 —— **不需要**，理由同上

所以缺的部分恰好都是"能从实机采集"或"根本不用"的。这是罕见的好局面。

**唯一真正的未知**是：作者那份 `hi3798mv320.dts` 写的是 `model = "Hivendor"` 的参考板，跟你手上这台 TBx1-2e（兆能/朝歌/长虹/创维代工，各省定制）硬件未必一致。**差异点集中在网口 PHY 和 eMMC**，这两个恰好是服务器最需要的。所以第 3 项验证（dump 实机 DTS 做 diff）是整条路上最关键的一步。

---

## 八、下一步

1. 跑 `recon-mv320.sh`，拿 `mv320-recon.txt` + `kconfig.txt`
2. dump `/sys/firmware/fdt`，拉回来
3. 把这三份东西给我

我拿到之后能做的是：
- 把实机 DTS 与 SDK 的 `hi3798mv320.dts` 逐节点 diff，列出需要改的地方
- 按你的实机参数改写 DTS
- 给出准确的编译命令和打包参数（基于原厂 boot.img 的 header）
- 给出刷写 + 回滚的完整命令

**在那之前，任何"编译好直接刷"的动作都是赌博。** 先把三份数据拿到。
