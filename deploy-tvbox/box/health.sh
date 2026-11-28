#!/bin/sh
# 机顶盒健康状态采集（在线时长/负载/内存/磁盘/U盘/温度/服务状态）。
# 输出纯文本，供邮件正文使用。
UP=$(cut -d. -f1 /proc/uptime)
DAYS=$((UP/86400)); HRS=$(((UP%86400)/3600)); MINS=$(((UP%3600)/60))
UPSTR="${DAYS}天${HRS}时${MINS}分"
LOAD=$(cut -d" " -f1-3 /proc/loadavg)
MEMT=$(awk '/MemTotal/{print $2}' /proc/meminfo)
MEMA=$(awk '/MemAvailable/{print $2}' /proc/meminfo)
MEMU=$(( (MEMT-MEMA)/1024 )); MEMT2=$((MEMT/1024))
MEMPC=$(( (MEMT-MEMA)*100/MEMT ))
DISK=$(df -h / | tail -1 | awk '{print $3"/"$2" ("$5")"}')
USB=$(df -h /mnt/usb 2>/dev/null | tail -1 | awk '{print $3"/"$2" ("$5")"}')
TEMP=$(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null); TEMPC=$((${TEMP:-0}/1000))
# 服务：用进程判断（盒子 busybox 无 ss/netstat，且 localhost 环回有坑）
S_BLOG=$(ps aux | grep "[h]ttpd -f -p 8080" >/dev/null && echo "✓" || echo "✗")
S_GAME=$(ps aux | grep "[h]ttpd -f -p 8090" >/dev/null && echo "✓" || echo "✗")
S_SYNC=$(ps aux | grep "[s]ave-sync.pl" >/dev/null && echo "✓" || echo "✗")
S_TRIG=$(ps aux | grep "[d]aily-trigger.sh" >/dev/null && echo "✓" || echo "✗")
echo "在线时长: $UPSTR"
echo "负载: $LOAD"
echo "内存: ${MEMU}M/${MEMT2}M (${MEMPC}%)"
echo "系统盘: $DISK"
echo "U盘: $USB"
echo "CPU温度: ${TEMPC}℃"
echo "服务: 博客$S_BLOG 游戏$S_GAME 存档同步$S_SYNC 每日任务$S_TRIG"
