# 内核编译完成 + 打包/rootfs 准备（2026-11-21）

## 里程碑：Hi3798MV320 内核 aarch32 编译成功 ✅

| 产物 | 位置 | 大小 | 说明 |
|---|---|---|---|
| vmlinux | C:\kb\kbuild\vmlinux | 17,391,324 | 完整内核 ELF，Linux 4.4.35 |
| zImage | C:\kb\kbuild\arch\arm\boot\zImage | 6,512,384 | 魔数 0x016f2818 正确 |
| hi3798mv320.dtb | C:\kb\kbuild\arch\arm\boot\dts\ | 28,362 | 设备树二进制 |
| **hi_kernel.bin** | **C:\kb\out\hi_kernel.bin** | **6,512,448** | **U-Boot uImage（海思 kernel 分区格式）** |

- 内核版本：Linux 4.4.35 `_hi3798mv320`（LOCALVERSION）
- 架构：ARM 32 位（aarch32），CPU_V7 / ABRT_EV7
- 工具链：MSYS2 arm-none-eabi-gcc 16.2.0 + binutils 2.47（Windows 上从零编出，无 WSL）

## 关键发现：海思 kernel 分区是 uImage，不是 Android boot.img

SDK `source/kernel/Makefile`：`BUILD_TGT_IMG = arch/arm/boot/uImage`，然后 `cp` 成 `hi_kernel.bin`。
实机 bootcmd（串口实测）：`mmc read 0 0x1FFFFC0 0x21000 0x10000;bootm 0x1FFFFC0`
→ U-Boot `bootm` 认 uImage 头。所以要把 zImage 包一层 64 字节 uImage 头。
- LOADADDR/ep = **0x02000000**（SDK 定义），zreladdr = 0x00008000
- 打包用 `C:\kb\bin\mk_uimage.py`（纯 python 生成 64 字节大端头，等价 mkimage -T kernel）

## 交付脚本

| 脚本 | 作用 |
|---|---|
| C:\kb\bin\pack-kernel.sh | zImage → hi_kernel.bin(uImage) + 拷 dtb，一键打包 |
| C:\kb\bin\mk_uimage.py | uImage 头生成器（替代缺失的 mkimage） |
| C:\kb\bin\build-rootfs.sh | **盒子侧**构建 armhf rootfs→ext4（解包/补usrmerge/chroot装sshd+docker/mke2fs） |
| C:\kb\bin\prepare-rootfs-kit.ps1 | **Windows侧**生成 rootfs-kit 套件（拷到盒子执行 build-rootfs.sh） |
| C:\kb\out\rootfs-kit\ | 套件：ubuntu-base-armhf tarball + build-rootfs.sh + configs/sources.list + README |

## 硬限制：rootfs 不能在 Windows 做

- `ln -s` 在 MSYS2 下 `Operation not permitted`（建 native symlink 需管理员+开发者模式）
- MSYS2 无 mke2fs/mkfs.ext4（e2fsprogs 不在仓库）
- 所以 ext4 rootfs 必须在 arm Linux（盒子本身/真 Linux/SD卡 Linux）上构建
- build-rootfs.sh 已内置 usrmerge 链接兜底（bin/lib/sbin → usr/*）+ 关键文件校验

## 下一步（等新 CH340 模块到货后）

1. 串口打通 → ONE-SHOT.ps1 dump 实机分区表 + /sys/firmware/fdt → dtc 反编译对比 hi3798mv320.dts
2. 确认实机 kernel 分区起始/大小/root= 参数（河南移动定制固件可能不同于 SDK 标准布局）
3. 备份原厂 boot/kernel 分区 → 写 hi_kernel.bin → 验证启动
4. 盒子侧跑 build-rootfs.sh 生成 rootfs.ext4 → 写入 rootfs 分区
5. CONFIG 已开 CGROUPS/MEMCG/OVERLAY_FS/NAMESPACES/DEVTMPFS/EXT4 → Docker 可用

## 硬件档案（串口实测）
CPU Hi3798MV320 / DDR4-2666 2GB 双通道16bit×2 / SK Hynix eMMC 7.31GiB HS400ES
原厂内核 Linux-4.9.118_hi3798mv320 aarch32 / U-Boot 2022.07 HENAN
SDK HiHuanglong V100R009C01SPC023 / ATF BL31 lts-v2.8.6
