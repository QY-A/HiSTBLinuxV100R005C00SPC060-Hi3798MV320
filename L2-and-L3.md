# 真适配：TBx1-2e / Hi3798MV320 能做到哪一层

> 这份文档回答一个问题：**"适配"具体指什么，每一层的成功率和代价是多少。**
> 结论先行：**L2 可做，L3 的前提不在我们手里。**

---

## 一、先把"适配"拆成三层

| 层级 | 目标 | 依赖 | 我能否帮你做完 | 成功率 |
|---|---|---|---|---|
| **L1** 用户态寄生 | Android 之上跑 Debian（chroot/proot），SSH 进去用 | 只要盒子有 shell | ✅ 已交付（`linuxdeploy-bootstrap.sh`） | 95% |
| **L2** 保留内核换用户态 | 开机**直接**进 Debian，不加载 Android 框架 | 能改 boot/recovery 的 ramdisk | ✅ 可以做，需要你配合 dump 镜像 | 70~85% |
| **L3** 全栈移植 | 自家 U-Boot + 自家内核 + 纯 Linux，彻底摆脱 Android | 海思 MV320 的内核源码 + bootloader 资料 | ⚠️ 天花板由海思决定 | 当前 <5% |

**L1 是"用"，L2 才是"适配"，L3 是"重造"。** 你要的大概率是 L2。

---

## 二、L2 为什么可行：原理

Android 的 `boot` 分区就是一个 **kernel + ramdisk** 的包：

```
boot.img
├── kernel      ← 海思的 Linux 内核，4.x，网口/HDMI/USB/eMMC/VPU 驱动全在里面
├── ramdisk     ← 一个很小的 rootfs，里面的 /init 负责挂载 /system /vendor /data，再拉起 zygote
└── dtb         ← 设备树，描述这块板子的硬件布局
```

**关键认识：内核本身就是一个 Linux 内核。** Android 只是跑在它上面的一个用户态发行版。

所以 L2 做的事情是：

> **内核原封不动，把 ramdisk 拆掉，换成"挂载你自己的 Debian rootfs 然后 switch_root 进去"。**

这样：
- 驱动全在（海思自己的内核，硬件支持 100%）
- 不用碰 secure boot 对 kernel 的校验
- 不用自己写 DTS、不用自己编内核
- 出问题就把原分区 dd 回去，几分钟恢复

这就是电视盒子上常见的 **"Android kernel + custom rootfs"** 路线。

---

## 三、L2 的三个变体，按安全性排序

### L2-a：刷到 `recovery` 分区（**推荐，双系统**）

海思盒子有独立的 `recovery` 分区，和 `boot` 互不影响。

- 正常开机 → 走 `boot` → 原 Android（IPTV 还能用）
- 按住 recovery 键开机 → 走 `recovery` → 你的 Debian

**好处**：原系统一个字节都不动，随时切回去，风险接近零。
**代价**：每次进 Linux 要按键（可以做一根改装线或 GPIO 触发，但不是必需）。

### L2-b：直接改 `boot` 分区（单系统）

开机直接进 Debian。干净，但没有退路——只能靠提前 dump 的镜像恢复。

### L2-c：不改分区，在 ramdisk 里加 hook

如果 `boot.img` 的 ramdisk 里 `/init` 是 shell 脚本而非二进制，可以直接加几行挂载逻辑。改动最小，但海思的 ramdisk 多半是二进制 init + `init.rc`，需要改成脚本。

---

## 四、L2 的实施步骤（以 L2-a 为例）

### 步骤 0：侦察（必须先做）

```powershell
adb push recon-mv320.sh /data/local/tmp/
adb shell "sh /data/local/tmp/recon-mv320.sh"
adb pull /data/local/tmp/mv320-recon.txt
adb pull /data/local/tmp/kconfig.txt
```

**要确认的四件事**：

1. `/proc/config.gz` 在不在 → 内核配置能否读到
2. `CONFIG_OVERLAY_FS` / `CONFIG_CGROUPS` / `CONFIG_USER_NS` 是不是 `=y` → 能不能跑 systemd、要不要 Docker
3. `/dev/block/by-name/vbmeta` 在不在、`ro.boot.verifiedbootstate` 是什么 → AVB 有没有开
4. `ro.crypto.type=file` 还是空 → `/data` 是否 FBE 加密（**加密的话 rootfs 只能放 U 盘**）

### 步骤 1：备份原分区（唯一后悔药）

```sh
# 有 root 才能读
dd if=/dev/block/by-name/boot     of=/data/local/tmp/boot.img
dd if=/dev/block/by-name/recovery of=/data/local/tmp/recovery.img
adb pull /data/local/tmp/boot.img
adb pull /data/local/tmp/recovery.img
```

把这两个文件存两份（电脑 + 网盘）。**这一步不做，后面别动。**

### 步骤 2：拆包

用 `teasiu/mkbootimg_tools`（专门支持海思的 dtb 打包）：

```bash
git clone https://github.com/teasiu/mkbootimg_tools
./mkboot recovery.img recovery_out/
# 产出：recovery_out/kernel, recovery_out/ramdisk.gz, recovery_out/dtb
```

### 步骤 3：做 Debian rootfs（放 U 盘）

> eMMC 只有 8G，且 `/data` 可能 FBE 加密 → **rootfs 放 U 盘的 ext4 分区**最稳。

在 x86 Linux（或 WSL）上：

```bash
# 做一个 4G 的 ext4 镜像文件
dd if=/dev/zero of=debian-rootfs.img bs=1M count=4096
mkfs.ext4 -L linuxroot debian-rootfs.img
mkdir -p /mnt/rootfs
mount -o loop debian-rootfs.img /mnt/rootfs

# debootstrap 拉 Debian
#   ⚠️ 架构修正：海思 STB 内核是 32 位（arch/arm），用 armhf 不是 arm64
#      先跑 recon 看 ro.product.cpu.abilist 确认；只有实机是 arm64-v8a 才用 arm64
apt install -y debootstrap qemu-user-static binfmt-support
debootstrap --arch=armhf --foreign bookworm /mnt/rootfs https://mirrors.tuna.tsinghua.edu.cn/debian/
cp /usr/bin/qemu-arm-static /mnt/rootfs/usr/bin/
chroot /mnt/rootfs /debootstrap/debootstrap --second-stage

# 基础配置
chroot /mnt/rootfs /bin/bash -c "
  echo 'linuxroot / ext4 defaults 0 1' > /etc/fstab
  echo debian > /etc/hostname
  passwd root
"
umount /mnt/rootfs
```

把这个 `debian-rootfs.img` 拷到 U 盘第一个分区（FAT32 也能放，ramdisk 里 loop 挂载即可）。

> 也可以直接在 U 盘上建 ext4 分区、把 debootstrap 结果写进去，省掉 loop 那一层，读写更快。两种都行。

### 步骤 4：替换 ramdisk 的 init

新建一个最小的 ramdisk：

```sh
#!/bin/sh
# 这是 Linux init（PID 1），负责找到 U 盘上的 rootfs 并 switch_root

mount -t proc  proc  /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev 2>/dev/null

# 等 USB 枚举
for i in $(seq 1 30); do
  [ -e /dev/sda1 ] && break
  sleep 1
done

mkdir -p /newroot
mount -t vfat /dev/sda1 /newroot          # rootfs.img 在 FAT32 上
# 或：mount -t ext4 /dev/sda1 /newroot    # 整分区就是 rootfs

# loop 挂载镜像
mkdir -p /newroot/mnt
mount -o loop /newroot/debian-rootfs.img /newroot/mnt

# 迁移挂载点
mount --move /proc  /newroot/mnt/proc
mount --move /sys   /newroot/mnt/sys
mount --move /dev   /newroot/mnt/dev

exec switch_root /newroot/mnt /sbin/init
```

把它编译成静态小二进制或直接用 `busybox sh` 做 init：

```bash
# 极简做法：用 busybox 当 init
mkdir -p ramdisk/{bin,dev,proc,sys,newroot,mnt}
cp /path/to/busybox-arm64 ramdisk/bin/busybox
for a in sh mount sleep mkdir switch_root; do ln -s busybox ramdisk/bin/$a; done
cp init.sh ramdisk/init && chmod +x ramdisk/init
cd ramdisk && find . | cpio -o -H newc | gzip > ../ramdisk.gz
```

### 步骤 5：重打包

```bash
./mkbootimg recovery_out/ new-recovery.img
# 保留原 kernel 和 dtb，只换 ramdisk
```

### 步骤 6：刷入 `recovery` 分区

```sh
adb push new-recovery.img /data/local/tmp/
adb shell "su -c 'dd if=/data/local/tmp/new-recovery.img of=/dev/block/by-name/recovery'"
```

### 步骤 7：启动进 Debian

断电 → 按住 recovery 触发键（不同代工厂不同，通常是 AV 孔内按键、机身 reset 孔、或上电瞬间按住遥控某个键）→ 上电。

看到 switch_root 成功、systemd 起来，就通了。

---

## 五、四个坑（每个都能单独卡死你）

### 坑 1：AVB / dm-verity 校验

如果侦察报告显示 `ro.boot.verifiedbootstate=green` 且存在 `vbmeta` 分区，改 `recovery` 可能触发校验失败。

- 多数海思运营商盒子的 `recovery` 不做强制校验（recovery 本身就是给刷机用的）
- 若校验：优先改 `vbmeta` 的 flags（`--disable-verity --disable-verification`），而不是硬碰

### 坑 2：`/data` 是 FBE 加密

Android 9 默认启用文件级加密。**加密状态下 ramdisk 阶段读不到 `/data`**。
→ 所以 rootfs 一律放 U 盘，不要指望塞进 eMMC 的 data 分区。

### 坑 3：内核功能缺失（systemd 起不来）

Android 内核常把 `CONFIG_CGROUP_*` 裁掉一部分，systemd 会报 `Failed to create cgroup`。
对策：sysvinit / runit / 甚至直接用 busybox init + 你自己的启动脚本。**不追求 systemd 也能跑服务。**

### 坑 4：网口驱动

海思的以太网是私有 `stmmac` 变种。内核里编进去了就没问题；如果只提供 `.ko` 模块，需要在 Debian 里 `insmod` 对应版本模块——**内核版本必须严格匹配**，模块 ABI 不兼容会直接失败。

---

## 六、回滚（写在心里）

```sh
# 任何时候变砖，只要有 TTL 或能进 fastboot：
adb shell "su -c 'dd if=/data/local/tmp/recovery.img of=/dev/block/by-name/recovery'"
```

更彻底的：**HiTool + USB-TTL 线刷**整个分区表（`docs/tutorial-basics/ttl-flash.md` 那套海思通用流程适用于此平台）。

---

## 七、L3 的真实门槛

> **本节已被 [L3-sdk-verification.md](L3-sdk-verification.md) 修正。**
> 简版：`84896150/HiSTBLinuxV100R005C00SPC060-Hi3798MV320` 里已经有别人写好的
> **MV320 设备树（1236 行）+ 内核 defconfig（4561 行）**，以及完整的 ATF / fastboot / 内核源码。
> 缺口只剩"板级分区表"和"bootloader 板级适配"——而这两样恰好**不需要**（沿用原厂 bootloader）。
> 所以 L3 有了新形态：**L3' = 只换内核，不动 bootloader**，成功率从 <5% 上调到 50~65%。
> 下面这段保留，作为"资料缺失时是什么局面"的参照。

L3 = 不依赖海思内核，跑自己的 U-Boot + 自己的 Linux 内核。这需要三样东西，缺一不可：

| 需要什么 | 现状（截至 2026-11-20） |
|---|---|
| **MV320 的内核源码**（能编译出可启动 Image） | 无。`teasiu/HiSTBLinuxKernel` 的 `arch/arm64/boot/dts/hisilicon/` 只有 `hi3796mv200` / `hi3798cv200` / `hi3798mv200` |
| **能替代的 bootloader**（DDR 初始化 + 启动链） | 无。海思的 secure boot 链私有，DDR 训练参数在闭源 `fastboot.bin` 里 |
| **MV320 的 DTS**（描述这块板子的硬件） | 无。`histb-mainline/patches` issue #1 刚在 2026-11-19 提出「GK6323V100C 好像是 mv320 的变种，希望增加支持」——**还没人做** |

**这一层的关键卡点不在代码量，在于资料是否公开。** 海思未放出的东西，写再多 C 代码也补不出来——DDR 时序参数、时钟树、pinmux、电源管理序列，全部在厂商 SDK 和签名的 bootloader 二进制里。

### 但 L3 有一条现实的推进路径

如果哪天出现下面任一条件，L3 就有戏：

1. 海思在开发者渠道放出 MV320 SDK（历史上 MV200/MV300 的 SDK 就是这么流出来的）
2. `histb-mainline` 项目把 GK6323/MV320 补上（可以盯这个 issue）
3. 有人从原厂固件里完整 dump 出内核 + 反推出 DTS 骨架

**在那之前，任何声称"能给你刷 MV320 版 Armbian/HiNAS"的说法，都是把 L1 包装成 L3 在卖。**

---

## 八、决策建议

```
你现在想要的是？
│
├─ 能 SSH 进去、能跑服务、能当下载机/NAS
│   └─> L1 已经给你了（linuxdeploy-bootstrap.sh），今天就能跑
│
├─ 开机直接进 Linux、不要 Android 那一套
│   └─> 走 L2-a（recovery 双系统）
│       先跑 recon-mv320.sh，把 kconfig 和分区表发我看
│
├─ 要 Docker / 要 K8s / 要折腾内核
│   └─> 别在这颗 MV320 上做。花 60~120 元买台 hi3798mv300 的盒子（CM301/CM201-2/M301H）
│       刷海纳思，一晚上搞定，功能比 L2 完整得多
│
└─ 就是要在这块板子上跑 mainline Linux
    └─> L3。先做侦察，然后我们去 histb-mainline 提 issue 推上游
        这是长期项目，不是一晚上的事
```

---

## 九、下一步就一件事

把 `recon-mv320.sh` 跑一遍，把这两份文件给我：

- `/data/local/tmp/mv320-recon.txt`
- `/data/local/tmp/kconfig.txt`

**这两份文件决定 L2 能不能做成**——尤其是 `CONFIG_*` 那几项和分区表布局。拿到之后我可以直接给你出 L2-a 的完整镜像（ramdisk 脚本、repack 命令、刷写命令、回滚命令），而不是通用模板。
