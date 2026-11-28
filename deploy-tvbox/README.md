# 旧电视盒子改 Linux 服务器（HiSilicon Hi3798MV320 实战）

把一台吃灰的运营商 IPTV 电视盒子（海思 Hi3798MV320，2GB 内存 / 8GB eMMC）
改成一台 7×24 常驻的轻量 Linux 服务器：托管静态博客、小游戏、存档同步，
并充当家庭自动化定时器（每天定时触发云端任务，结果邮件推送）。

> 本文是"踩完坑之后的复盘"，不是理论教程。很多细节是这颗定制芯片/原厂
> U-Boot 特有的，照抄请注意。

---

## 0. TL;DR

- **不换硬件、不编内核**：保留原厂内核（Linux 4.9.118）+ 原厂 U-Boot。
- **用原厂启动链**：原厂内核启动参数是 `root=/dev/mmcblk0p18 init=/init`，
  所以只要把 Debian/Ubuntu armhf rootfs 写进 `system` 分区（p18），
  额外做 `/init` 软链，就能"原生"进 Linux，无需改内核/boot.img。
- **极简 init**：那颗内核没有 systemd 要的 cgroup/devtmpfs，所以
  systemd 起不来。用一个手写 `/init`（本仓库 `box/init`）当 PID1 完成全部启动。
- **U 盘做数据盘**：数据分区（FAT32）+ 独立 swap 分区，swap 掉电坏了不碰数据。
- **自动化跑在云端**：抖音续火花、论坛签到这类需要干净公网 IP 的任务，
  跑在云端节点（本文用 InstaBox），盒子只负责"到点触发 + 发邮件"。

---

## 1. 硬件与固件摸底

| 项 | 值（示例，实际以你的盒子为准） |
|---|---|
| SoC | HiSilicon Hi3798MV320（ARM Cortex-A53，armv7l） |
| 内存 / 存储 | DDR 2GB / eMMC ~7.3GiB |
| 原厂内核 | Linux 4.9.118_hi3798mv320（aarch32） |
| Bootloader | U-Boot 2022.07 |
| 安全固件 | ATF BL31 |

**关键坑位（务必先搞清）**：
- 这代海思 U-Boot 的 USB 主机驱动有 BUG，`fatls usb 0` 会触发
  `BUG at drivers/usb/host/xhci-ring.c abort_td()` 整机复位 → **U 盘刷机不可用**，
  只能走串口 + TFTP。
- 刷机需要 USB-TTL 串口（115200）进 U-Boot 命令行，且在开机 `bootdelay`
  窗口内发 Ctrl+C 打断 autoboot。CDC-ACM 的廉价模块经常"发几条就死"，
  认准 **CH340（1A86:7523）** 这类稳定模块。

> 详细刷机/救砖/分区/rootfs 写入全流程见 `docs/`。本仓库重点给"能跑的最终形态"。

---

## 2. 仓库结构

```
.
├── box/                    # 放到机顶盒上的脚本
│   ├── init                # 极简 PID1（挂盘/网络/服务/定时/收僵尸）
│   ├── reaper.sh           # PID1 僵尸回收
│   ├── swap-check.sh       # swap 掉电自愈（坏了自动重建）
│   ├── health.sh           # 健康状态采集
│   ├── mailer.sh           # QQ 邮箱 SMTP 发信（HTML）
│   ├── build_mail_html.sh  # 生成每日汇总 HTML 邮件
│   └── daily-trigger.sh    # 每天定时触发云端任务并邮件汇总
├── cloud/                  # 放到云端执行节点（InstaBox）上的脚本
│   ├── daily_new.sh        # 抖音：检测互动→未互动才发兜底
│   ├── streak_check.py     #   火花互动状态检测
│   ├── daily_mt.sh         # MT 论坛签到
│   ├── mt_sign.py          #   签到实现（Playwright）
│   ├── daily_ws.sh         # WatchStore 签到抽奖
│   └── ws_auto.py          #   纯 API 实现
├── config/
│   └── config.example      # 复制为 config/config 填自己的值（已 gitignore）
└── docs/                   # 刷机/部署详细文档
```

---

## 3. 部署步骤

### 3.1 盒子侧

```sh
# 1) 把 box/ 下的脚本放到盒子 /root/ 和 /opt/busybox
#    （/opt/busybox 是一个静态 busybox 二进制，提供 httpd/mkswap 等）
# 2) 放配置
cp config/config.example /root/config   # 填入你的网络/邮箱/云端凭据
chmod 600 /root/config
# 3) 装机
cp box/reaper.sh box/swap-check.sh box/health.sh box/mailer.sh \
   box/build_mail_html.sh box/daily-trigger.sh /root/
chmod +x /root/*.sh
# 4) 用 box/init 作为 PID1（覆盖内核挂载 p18 后执行的 /init）
cp box/init /init && chmod +x /init
# 5) 重启盒子（务必手动断电重启，避免文件系统受损）
```

### 3.2 云端节点侧（InstaBox 或其他 VPS）

```sh
# 目录约定：/data/home/{dy,mt,ws}
# 把 cloud/ 下脚本放到对应目录，各自建 .venv 装依赖：
#   dy: 抖音 web 自动化项目 + streak_check.py + daily_new.sh
#   mt: mt_sign.py + daily_mt.sh（Playwright）
#   ws: ws_auto.py + daily_ws.sh（只需标准库）
# 各 daily_*.sh 输出一行 RESULT_LINE=... 供盒子解析。
```

### 3.3 验证

```sh
# 盒子：
cat /proc/uptime          # 确认刚重启
free -m | grep -i swap    # swap 已启用
ps aux | grep [d]aily-trigger   # 定时器在跑
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/  # 200
```

---

## 4. 这套方案踩过的坑（精华）

1. **systemd 起不来** —— 内核 `CONFIG_CGROUP_*` 未开、无 devtmpfs。
   用极简 `/init` 当 PID1，配 `reaper.sh` 收僵尸（否则 82 个僵尸秒堆）。
2. **swap 放 U 盘文件 = 灾难** —— 掉电时 swap 疯狂写把 exFAT/FAT 表写花。
   改成**独立 swap 分区**（`mkswap /dev/sdaN`），并用 `swap-check.sh` 开机自愈。
3. **QQ 邮箱 SMTP** —— `curl` 的 AUTH PLAIN 不兼容（exit 67），必须用
   `openssl s_client` 走 AUTH LOGIN；base64 正文必须保留 76 列 CRLF 换行，
   挤成一整行会被 QQ 拒收。
4. **进程脱离** —— 无 systemd/cron，`setsid &` 经 SSH 起会被 SIGHUP 杀。
   用 `start-stop-daemon --background` 守护。（`/init` 里 PID1 起的 setsid 不受影响。）
5. **重启** —— 某些海思盒子 `nohup reboot &` 根本不执行；刷机期用 `reboot -f` 有风险。
   **日常养成手动断电重启的习惯**，避免掉电写坏 U 盘。
6. **Caddy 换不上** —— 官方 Go 静态二进制在这颗老定制内核上直接崩（吐乱码），
   Go runtime 要的系统调用/内存行为它给不了。**busybox httpd 才是稳的**，别折腾。

---

## 5. 安全与免责

- 本项目所有凭据（邮箱授权码、云端 API Key、机器 ID、登录 cookie/token）
  均外置到 `config/config`，且被 `.gitignore` 忽略，**示例里只有占位符**。
- 刷机有变砖风险，操作前务必备份原厂 `boot` 分区与分区表。
- 仅供个人合法用途，改造自己的设备。

## License

MIT（见 LICENSE）。
