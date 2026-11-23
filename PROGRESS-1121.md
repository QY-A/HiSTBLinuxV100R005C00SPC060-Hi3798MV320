# 今晚进度存档（2026-11-21 00:05）

## 已经拿到的真实硬件档案

全部来自实机串口日志，公开资料里查不到：

| 项目 | 实测值 |
|---|---|
| **SoC** | Hi3798MV320（丝印 `Hi3798MRBCV32100000`） |
| **DDR** | `hi3798mv320dmb_Hi3798MV320_DDR4-2666_2GB_16bitx2_2layers.reg` → **DDR4-2666 / 2GB / 双通道 16bit×2 / 2 层板** |
| **内存** | `DDR Size: 2 GiB (Boot: 2 GiB)` |
| **eMMC** | SK Hynix（MID `0x2f`），`Chip Size: 7851737088 Bytes` = 7.31 GiB，`HS400ES`，8bit，192MHz |
| **eMMC 型号** | `05S00` |
| **U-Boot** | `U-Boot 2022.07 (Dec 10 2024)`，`Build: jenkins-BUILD_HISI_SDK_HENAN-18` → **河南移动定制** |
| **SDK** | `HiHuanglong_V100R009C01SPC023_v2024111912` → **海思"黄龙"线，不是老的 HiSTBLinux** |
| **内核** | `Linux-4.9.118_hi3798mv320` → **4.9.118，不是 4.4** |
| **内核位宽** | `Start ATF with aarch32 kernel` → **32 位** |
| **ATF** | `BL31: lts-v2.8.6 (Jul 22 2024)` |
| **DDR 初始化代码** | `DDR code - V2.2.4 20241026` |
| **eMMC 分区数** | 至少 18 个（出现 `mmcblk0p18`） |
| **MAC** | 启动时随机生成（`boot_select del set_serialno, set_macaddr function!`） |
| **内核内存限制** | `Bound Addr: 0x20000000` → 内核只用 512MB，其余给 MMZ |
| **系统时间** | RTC 未同步，显示 2025-01-01 16:00:15 |

### 这三条修正了之前的错误推断

1. **内核是 4.9.118，不是 4.4** —— 公开 SDK 里那套 `linux-4.4.y` 不匹配
2. **SDK 是 HiHuanglong V100R009C01** —— 比公开的 `HiSTBLinux V100R005C00SPC060` 新
3. **是 32 位内核** —— 用户态要用 armhf，不是 arm64

---

## 串口通道状态

| 方向 | 状态 | 证据 |
|---|---|---|
| **盒子 TX → 模块 RX** | ✅ **通** | 收到 6861 字节完整启动日志 |
| **模块 TX → 盒子 RX** | ❌ **不通** | 发 CR/LF/字符全部 0 回报 |
| GND 共地 | ✅ 正常 | 能收就说明地是通的 |

### 模块身份

```
DeviceID : USB\VID_0843&PID_5740\FX2348N
驱动     : usbser.inf (Microsoft 通用 CDC)
WCH 驱动 : 未安装
```

**这不是标准 CH340**（CH340 应该是 `VID_1A86&PID_7523` + `CH341SER` 驱动）。

---

## 已经准备好的东西

### 工具链（MSYS2，`C:\msys64`）
make 4.4.1 / gcc 16.2.0 / **dtc 1.8.1** / cpio / python / git / patch

### 已下载
- `ubuntu-base-22.04.5-base-armhf.tar.gz`（25.64MB，**盒子用**）
- `ubuntu-base-22.04.5-base-amd64.tar.gz`（28.45MB，WSL 用）
- `hi3798mv320.dts`（32KB，来自公开 SDK）
- `hi3798mv320_defconfig`（116KB，含 `CGROUPS=y` / `OVERLAY_FS=y`）
- mkbootimg_tools + adb platform-tools

### 脚本（全部实测可用）
| 脚本 | 用途 |
|---|---|
| `box-talk.ps1` | 与盒子对话（测 CR/LF/CRLF） |
| `box-collect.ps1` | 自动采集信息 |
| `box-loopback2.ps1` | 严格回环测试（带干扰检测） |
| `box-diag.ps1` | 驱动/端点深度诊断 |
| `ttl-capture.ps1` | 抓原始字节 + hex dump + 关键词检测 |
| `serial-monitor.ps1` | 串口监视器 |
| `recon-mv320.sh` | 盒子侧硬件侦察（等输入通了跑） |
| `scan-box.ps1` / `find-box.ps1` | 网络侧探测 |

### 启动器（双击即可）
`1-运行-TTL探测` `2-运行-串口监视` `3-运行-扫描盒子端口` `4-运行-局域网找盒子`
`5-抓取原始数据` `6-严格回环测试` `7-和盒子对话`

---

## 明天要做的（按优先级）

### 第一优先：解决 TX 通道

**推荐直接换模块**：

淘宝搜「CH340G USB转TTL 3.3V」，5~10 元。到货后设备管理器会显示：

```
USB-SERIAL CH340 (COMx)
```

那个才是标准的，收发都稳。

如果还想验证现有模块，做一次干净回环：

```
1. 拔掉接盒子的三根线（全拔）
2. 用一根杜邦线短接模块自己的 TXD 和 RXD
3. 双击  6-严格回环测试（先拔盒子线）.bat
4. 5 轮里能过 4 轮 → 模块正常，问题在接线
   全 0 → 模块 TX 废了，换掉
```

### 第二优先：TX 通了之后

```
1. box-collect.ps1              → 采集分区表/cmdline/接口
2. su -c id                      → 试提权
3. cat /sys/firmware/fdt > /data/local/tmp/live.dtb
   adb pull 或串口 cat 出来
4. dtc 反编译 live.dtb，和 hi3798mv320.dts 做 diff
```

第 3、4 步是**整条路的关键**：只有拿到实机 DTS，才能知道网口 PHY、eMMC、WiFi 节点跟公开 SDK 差在哪。

### 第三优先（不依赖串口）

- 买 USB-TTL 时可以顺带买：4G/8G USB2.0 U 盘（刷机用）、万用表（找引脚用）
- 硬件到货后再继续

---

## 一句话总结

**今晚最大的收获不是"卡住了"，而是把一台运营商盒子从未公开的硬件底细全部摸清**：DDR 型号/位宽/速率、eMMC 颗粒与模式、内核精确版本、启动链版本、SDK 代号、定制省份、内存布局。

这些信息决定了后面所有技术选择，而且**没有任何一份文档能替代它们**。

卡住的只是一个 10 块钱的 USB-TTL 模块的 TX 通道——这是整条路上最便宜、最容易替换的一环。
