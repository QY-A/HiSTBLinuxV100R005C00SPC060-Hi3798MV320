# 故障预演与排障手册

> 面向 TBx1-2e（Hi3798MV320）。每一条都写了「怎么判断」和「怎么处理」，不写空话。
> 依据来自：SDK 里的 `hi3798mv320.dts`（1237 行，已下载到本地）、铭牌、社区实测。

---

## 零、先分清"无线网不可用"是哪一种

这三个是完全不同的问题，混在一起讨论会走错方向：

| 场景 | 现象 | 本质 |
|---|---|---|
| **A. 机顶盒没有 WiFi** | 盒子设置里找不到无线网络 | 硬件没装 WiFi 模块，或 DTS 没定义 |
| **B. 电脑/WSL 上不了网** | WSL 里 ping 不通外网 | WSL2 的 NAT 虚拟网卡问题 |
| **C. 刷完 Linux 后没网** | 盒子起不来了，但网口灯不亮 | 网口 PHY 驱动或 DTS 配置问题 |

---

## 一、机顶盒到底有没有 WiFi

### 1.1 DTS 里的实证（我查过了）

在 SDK 的 `hi3798mv320.dts` 里搜索 wifi 相关节点，结果：

```
搜 wifi / wl_ / bcm / rtl8 / qca / 8189 / 8821  →  零命中
```

**没有任何无线节点。** 但存在这些相关节点：

| 节点 | 位置 | 说明 |
|---|---|---|
| `sdio` | `/soc/hi3798mv320.SD@f9c40000`（L286） | SD 控制器，**这个接口在多款海思盒子上接 WiFi 模块**（SDIO WiFi） |
| `ethernet@f9840000` | L683 | 有线网口 |
| `ethernet_phy@0` | L702 | 内置 PHY |

**结论**：作者移植这份 DTS 时没写 WiFi。原因只有两种可能——

1. **这块板子本来就没有 WiFi 硬件**（运营商百兆机型常见做法，省成本）
2. 有硬件，但作者没适配

### 1.2 怎么判断你的机器属于哪种

**方法一：看主板（最直接）**

拆开看，找这几样东西：

```
□ 一个约 8×8mm 的小芯片，旁边有"WIFI"或"BT"丝印
□ 一条细细的天线（黑色或白色软线），末端接在板子的金属卡座上
□ 板上印着 ANT1 / ANT2 的焊盘（可能没接天线）
□ 一个小屏蔽罩，尺寸比 SoC 小很多
```

**有一个就算有硬件。**

**方法二：从原厂系统里读真实 DTS（最准）**

刷机前，用 TTL 或 adb 拿到 shell，执行：

```sh
cat /sys/firmware/fdt > /sdcard/live.dtb
# 或
cp -r /proc/device-tree /sdcard/devtree
```

拉回电脑反编译：

```bash
dtc -I dtb -O dts -o live.dts live.dtb
grep -iE 'wifi|sdio|wl_|bcm|rtl|qca' live.dts
```

**原厂固件的 DTS 会如实反映你的板子有没有 WiFi。** 这是最权威的判断。

### 1.3 三种情况分别怎么办

| 情况 | 处理 |
|---|---|
| **硬件没有 WiFi** | 只能用有线。**对服务器来说完全够用**——百兆跑 AList / qBittorrent / SSH / nginx 绰绰有余 |
| **有硬件，原厂 DTS 有节点** | 把原厂 DTS 里的 WiFi 节点（`sdio` 下面的子节点、`wl_reg_on` GPIO、`interrupt` 等）抄到 SDK 的 `hi3798mv320.dts` 里，重新编译 |
| **有硬件，但找不到驱动** | SDK 里有 `source/component/wifi/drv/`，包含 `pcie_qca6174`、`sdio_qca6174a` 等。要确认你的模块型号（Realtek RTL8189/8821、Broadcom AP6xxx、Qualcomm QCA6174），再编译对应驱动 |

> **我的建议：别在 WiFi 上耗时间。** 这台盒子当服务器，有线百兆是正确选择——延迟低、不掉线、不用折腾驱动。WiFi 留给手机和笔记本。

---

## 二、有线网络：DTS 里的真实配置

```dts
ethernet@f9840000 {
    phy-mode = "mii";
    internal-phy;
    phy-handle = <0x12>;
    phy-gpio-bit = <0x06>;
    phy-gpio-base = <0xf8b22000>;
    reg = <0xf9840000 0x1000 0xf984300c 0x04>;
    reset-names = "port_reset\0macif_reset\0phy_reset";

    ethernet_phy@0 {
        phy_fixup_id = <0x1cc878>;
        phy_fixup0 = <0x1f0d08 0x00 0x110100 0x02 0x1f0000 0x00>;
    };
};
```

关键点：

- **`phy-mode = "mii"` + `internal-phy`** → 内置百兆 PHY，不是外挂芯片
- **`phy_fixup_id = 0x1cc878`** → PHY 的 OUI/型号 ID，驱动靠这个匹配
- **`phy_fixup0`** → 上电后要打的寄存器序列（6 组 `寄存器 掩码 值`）

### 网口不通的排查顺序

```
1. 网口灯亮不亮
   ├─ 不亮 → PHY 没上电 / reset GPIO 不对 / DTS 没匹配到
   └─ 亮但 ping 不通 → MAC 层通了，问题在上层（IP 配置、驱动收包）

2. dmesg 里看
   dmesg | grep -iE 'eth|phy|higmac|stmmac'
   ├─ 有 "eth0: link up" → 物理链路 OK
   ├─ 无输出 → 驱动没加载（检查 CONFIG_HIGMAC 或模块）
   └─ 有 "PHY not found" → phy_fixup_id 不对，PHY 型号不匹配

3. ifconfig / ip link
   ├─ 没有 eth0 → 驱动或 DTS 问题
   └─ 有 eth0 但 DOWN → ip link set eth0 up

4. 手动配 IP 排除 DHCP 问题
   ifconfig eth0 192.168.10.50 netmask 255.255.255.0
   ping 192.168.10.1
```

**如果换了内核后网口不通**，最可能是 `phy_fixup_id` 和你实际板子的 PHY 型号对不上。处理办法：从原厂 DTS 里抄这个值（`dtc` 反编译后 grep `phy_fixup`）。

---

## 三、怎么连接机顶盒（四条通道，按优先级）

### 通道 1：TTL 串口（**最重要，先搞这个**）

**为什么必须先有它**：它是唯一在"系统起不来"时还能用的通道。刷机失败、内核 panic、bootloader 卡住——都靠它救。

**接线**（只接三根）：

```
USB-TTL 模块              盒子主板调试口
   GND  ───────────────  GND      ← 必须共地
   RXD  ───────────────  TX       ← 交叉
   TXD  ───────────────  RX       ← 交叉
   3V3  ──── 悬空不接 ──  VCC      ← 接了可能烧
```

**参数**：115200 8N1，无流控。

**用我给你的工具**（不用装 PuTTY）：

```powershell
.\serial-monitor.ps1 -Port COM3 -LogFile box.log
```

然后给盒子上电，应该看到：

```
Bootrom start
Hiboot ...
DDR ...
Fastboot ...
eMMC ...
Booting Linux ...
```

**看到这些 = 通道打通。**

### 通道 2：ADB over USB

需要 **USB 双公头 A-A 线**（盒子那个 USB 口是 device 模式才行）。

```powershell
.\platform-tools\adb.exe devices
```

原厂固件下大概率不显示——因为 adbd 没开。刷了第三方固件后才有。

### 通道 3：ADB over TCP（刷完固件后最常用）

```powershell
# 先用路由器查 IP，或 TTL 里 ifconfig
.\platform-tools\adb.exe connect 192.168.10.x:5555
.\platform-tools\adb.exe devices
.\platform-tools\adb.exe shell id
```

### 通道 4：SSH（最终目标）

Linux 跑起来后：

```powershell
ssh root@192.168.10.x
```

**建议在路由器里给盒子绑定静态 IP**（MAC `48:E5:33:F8:F1:61`），省得每次查。

---

## 四、刷机失败场景（U 盘短接强刷）

| 现象 | 原因 | 处理 |
|---|---|---|
| 插上电毫无反应，电视无画面 | 短接点没接触好 / 没触发 | 重新短接，确保金属接触；上电后听到"叮"声立刻松手 |
| 卡在某个百分比不动 | 包与容量不匹配（2+8 vs 2+16） | 换对应容量的包 |
| 进度条跑到一半显示"很遗憾，未能升级成功" | 包与代工厂/省份不匹配 | 换包；论坛里山东、江苏的机器有专门版本 |
| 刷完黑屏但 TTL 有输出 | 分区表与包不匹配 | TTL 进 bootloader，`mmc write` 回原厂备份 |
| 刷完无限重启 | bootargs 或 dtb 不对 | TTL 看最后一行日志，定位在哪一步挂的 |
| 遥控失灵 | 红外码不匹配 | 换固件；或用 USB 遥控/手机 App |
| 彻底不亮、TTL 也无输出 | bootloader 被覆盖 | **HiTool + TTL 线刷整个分区表**（最后的救命手段） |

### 关键预防措施

**刷机前必须做的备份**（有 root 后）：

```sh
dd if=/dev/block/by-name/boot     of=/data/local/tmp/boot.img
dd if=/dev/block/by-name/recovery of=/data/local/tmp/recovery.img
dd if=/dev/block/by-name/dtb      of=/data/local/tmp/dtb.img
adb pull /data/local/tmp/boot.img
adb pull /data/local/tmp/recovery.img
adb pull /data/local/tmp/dtb.img
```

**这三个文件存两份**（电脑 + 网盘）。没有它们，变砖就只能靠 HiTool 全量刷。

---

## 五、内核启动失败场景（L3' 换内核时）

这是最容易出事的地方。按"卡在哪个位置"来定位：

| 卡在哪里 | 说明 | 处理 |
|---|---|---|
| **完全没有输出** | bootloader 没加载 kernel，或串口不对 | 检查 dtb 分区是否被覆盖；串口 TX/RX 是否接反 |
| **`Uncompressing Linux...` 之后没了** | 内核解压了但没跑起来 | 内核与 bootloader 的启动协议不匹配（可能是 32/64 位或 image 格式问题） |
| **`Starting kernel ...` 之后没了** | 内核准入，但在早期初始化挂掉 | **最常见**。DTS 与实际硬件不符（内存地址、串口基址、时钟） |
| **`Kernel panic - not syncing: VFS`** | 内核起来了，但找不到 rootfs | bootargs 里的 `root=` 不对；rootfs 没挂上 |
| **panic: `Unable to mount root fs`** | 同上 | 检查 U 盘是否插好、分区格式（ext4）、`root=/dev/sda1` 是否正确 |
| **起来了但没有 eth0** | 网口驱动/DTS 问题 | 见第二节排查 |
| **起来了但 eMMC 认不到** | MMC 控制器或 DTS 问题 | `dmesg \| grep mmc`；检查 `himciv200.MMC@f9830000` 节点 |
| **内存只认到一半** | `memory` 节点大小不对 | 从原厂 DTS 抄 `reg` 值 |

### 最安全的试错方式（强烈建议）

**不要直接刷 boot 分区。** 用 TTL + tftp 把内核加载到内存里试：

```
# 在 bootloader 控制台里
setenv ipaddr 192.168.10.60
setenv serverip 192.168.10.17     # 你电脑的 IP
tftp 0x1000000 zImage
tftp 0x2000000 hi3798mv320.dtb
bootz 0x1000000 - 0x2000000
```

**成功就看到内核日志，失败就断电重来——eMMC 一个字节都没动。** 这是反复试错的唯一正确姿势。

（需要在电脑上开个 TFTP 服务器，Windows 可以用 `tftpd64`。）

---

## 六、环境问题（WSL / 编译）

| 问题 | 原因 | 处理 |
|---|---|---|
| `wsl --status` 返回 50 | 功能启用了但没重启 | 重启。`CBS RebootPending=True` 就是这个状态 |
| `wsl --install` 卡住不动 | 下载 1065MB 的 AppxBundle，微软 CDN 国内 0.09 MB/s | 改用 `04-import-ubuntu-mirror.ps1`，28.5MB / 3 秒 |
| WSL 里 `ping` 不通外网 | NAT 虚拟网卡 DNS 问题 | `sudo rm /etc/resolv.conf && echo 'nameserver 223.5.5.5' \| sudo tee /etc/resolv.conf` |
| 局域网访问不到 WSL 里的服务 | WSL2 是 NAT，不在同一网段 | 在 Windows 上做端口转发：`netsh interface portproxy add v4tov4 listenport=80 connectport=80 connectaddress=<WSL_IP>` |
| `apt update` 慢 | 没换源 | `02-setup-build-env.sh` 已自动换清华源 |
| SDK 编译报 `gcc: error` 一堆 | 工具链版本太新 | 用 22.04（GCC 11）；或 `apt install gcc-12 g++-12` 后 `make CC=gcc-12` |
| `python: command not found` | 老脚本用 python2 语法 | `apt install python2` 后 `ln -sf /usr/bin/python2 /usr/bin/python` |
| `libncurses.so.5: cannot open` | 老二进制依赖 ncurses5 | `apt install libncurses5 libtinfo5` |
| 交叉编译 `No such file or directory`（明明有文件） | 工具链是 32 位 ELF，缺 i386 运行库 | `dpkg --add-architecture i386 && apt install libc6:i386 libstdc++6:i386` |

---

## 七、电源与散热（长期运行的隐性杀手）

| 项 | 数据 | 建议 |
|---|---|---|
| 电源 | 12V ⎓ 1.5A（18W） | 用原装适配器。**别用 12V 1A 的**，挂 U 盘或硬盘会掉电重启 |
| 功耗 | 实测约 6~9W | 一年电费约 30~45 元 |
| 散热 | 塑料壳、无风扇 | 垫高 1~2cm 通风；别塞进密闭电视柜；夏天注意 |
| 存储 | 8G eMMC（Android 占 4~5G） | **必须外接 U 盘/硬盘**，否则跑几个服务就满 |

**掉电测试**：装好系统后，反复插拔电源 5 次，确认每次都能正常起来。这是服务器化的基本要求。

---

## 八、出现问题的标准动作

```
1. 先看 TTL 串口日志 —— 90% 的问题在这里能定位
2. 看 dmesg —— 内核层的问题
3. 看 /data/local/tmp/mv320-recon.txt —— 之前采集的硬件信息
4. 看 auto-setup.log / bootstrap.log —— 环境搭建的日志
5. 对比原厂 DTS 和 SDK DTS —— 差异点就是问题点
```

**永远保留原厂 boot/recovery/dtb 的 dd 备份。** 有了它，任何软件层面的问题都能 30 秒恢复。
