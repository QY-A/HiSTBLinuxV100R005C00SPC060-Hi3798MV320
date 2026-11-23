# 内核手动启动成功配方（2026-11-21 验证）

## 关键突破
手动 bootm 必须**先** `mmc read 0 0x8020000 0x10000 0x1000`
（把 BL31/ATF 加载到 0x8020000），否则 ATF 无正确 BL31 → Start Warm Reseting。

## 完整可启动序列（U-Boot fastboot# 下）
```
mmc read 0 0x8020000 0x10000 0x1000      # BL31/ATF (ARM64指令码)
mmc read 0 0x1FFBFC0 0x38000 0x7800      # boot分区 Android boot.img -> 0x1FFBFC0
mmc read 0 0x3FFBFC0 0x19000 0x3C        # dtb分区 -> 0x3FFBFC0
bootm 0x1FFBFC0 - 0x3FFC000              # 内核+dtb
```
成功标志：Start ATF with aarch32 kernel → BL31: lts-v2.8.6 → Uncompressing Linux... done → console:/ $

## 换成自己的内核（下一步实验，只写内存不写分区）
```
mmc read 0 0x8020000 0x10000 0x1000      # BL31 必须
tftp 0x02000000 hi_kernel.bin            # 我们编的 4.4.35 uImage
mmc read 0 0x3FFBFC0 0x19000 0x3C        # 原厂dtb
bootm 0x02000000 - 0x3FFC000             # 或用 0x3FFBFC0+0x40
```
注意：uImage load/entry=0x02000000，bootm 会自动 relocate。
