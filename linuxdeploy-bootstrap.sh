#!/bin/bash
# ============================================================
# linuxdeploy-bootstrap.sh
# 在 TBx1-2e 上跑的 Debian 用户态里做一次性初始化：
# 换源 -> 基础工具 -> sshd -> nginx -> AList -> qBittorrent
# 适用：LinuxDeploy 的 chroot（有 systemd）或 Termux 的 proot（无 systemd）
# 用法： bash /root/linuxdeploy-bootstrap.sh
# ============================================================
set -uo pipefail

LOG=/root/bootstrap.log
# 进程替换在部分 proot 环境不可用，探测后回退到纯文件日志
if { true > >(cat) ; } 2>/dev/null; then
  exec > >(tee -a "$LOG") 2>&1
else
  exec >>"$LOG" 2>&1
  echo "日志写入 $LOG（另开终端 tail -f 查看进度）"
fi
echo "===== $(date) start ====="

ARCH=$(dpkg --print-architecture)
HAVE_SYSTEMD=0
[ -d /run/systemd/system ] && HAVE_SYSTEMD=1

echo "[i] arch=$ARCH systemd=$HAVE_SYSTEMD"

# ---------- 1. 换源 ----------
case "$ARCH" in
  arm64) TUNA_ARCH=arm64 ;;
  armhf) TUNA_ARCH=armhf ;;
  *)     TUNA_ARCH=$ARCH ;;
esac

if [ -f /etc/apt/sources.list ] && ! grep -q "tuna" /etc/apt/sources.list; then
  echo "[+] 切换到清华源 ($TUNA_ARCH)"
  cp /etc/apt/sources.list /etc/apt/sources.list.bak 2>/dev/null
  cat > /etc/apt/sources.list <<EOF
deb https://mirrors.tuna.tsinghua.edu.cn/debian/ bookworm main contrib non-free non-free-firmware
deb https://mirrors.tuna.tsinghua.edu.cn/debian/ bookworm-updates main contrib non-free non-free-firmware
deb https://mirrors.tuna.tsinghua.edu.cn/debian-security bookworm-security main contrib non-free non-free-firmware
EOF
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq || echo "[!] apt update 有报错，继续"

# ---------- 2. 基础工具 ----------
echo "[+] 安装基础工具"
apt-get install -y --no-install-recommends \
  openssh-server nginx curl wget ca-certificates unzip tar \
  vim htop tmux procps net-tools iproute2 rsync git \
  qbittorrent-nox supervisor locales tzdata || true

# 时区 & locale
ln -sf /usr/share/zoneinfo/Asia/Shanghai /etc/localtime 2>/dev/null
echo "Asia/Shanghai" > /etc/timezone 2>/dev/null || true
sed -i 's/^# *zh_CN.UTF-8/zh_CN.UTF-8/' /etc/locale.gen 2>/dev/null
locale-gen 2>/dev/null || true

# ---------- 3. sshd ----------
echo "[+] 配置 sshd"
mkdir -p /run/sshd /var/run/sshd
SSHD_CONF=/etc/ssh/sshd_config
[ -f "$SSHD_CONF" ] && {
  sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin yes/'   "$SSHD_CONF"
  sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication yes/' "$SSHD_CONF"
  sed -i 's/^#\?ClientAliveInterval.*/ClientAliveInterval 60/' "$SSHD_CONF"
  grep -q "^ClientAliveCountMax" "$SSHD_CONF" || echo "ClientAliveCountMax 3" >> "$SSHD_CONF"
}
ssh-keygen -A 2>/dev/null || true

if [ "$HAVE_SYSTEMD" = "1" ]; then
  systemctl enable ssh 2>/dev/null || systemctl enable sshd 2>/dev/null || true
  systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null || true
else
  /usr/sbin/sshd 2>/dev/null || true
fi

# 改密码提示
echo "[!] root 密码请立刻修改： passwd root"

# ---------- 4. nginx ----------
echo "[+] 配置 nginx"
mkdir -p /var/www/html
cat > /var/www/html/index.html <<'EOF'
<!doctype html><meta charset=utf-8><title>TBx1-2e</title>
<h1>Hi3798MV320 / Debian</h1><p>up.</p>
EOF
if [ "$HAVE_SYSTEMD" = "1" ]; then
  systemctl enable nginx 2>/dev/null; systemctl restart nginx 2>/dev/null || true
else
  nginx 2>/dev/null || true
fi

# ---------- 5. AList ----------
echo "[+] 安装 AList (arm64)"
ALIST_DIR=/opt/alist
if [ ! -x "$ALIST_DIR/alist" ]; then
  mkdir -p "$ALIST_DIR"
  # 官方安装脚本依赖 systemd，这里直接取 release 二进制
  TAG=$(curl -fsSL https://api.github.com/repos/AlistGo/alist/releases/latest | grep -o '"tag_name": *"[^"]*"' | cut -d'"' -f4)
  [ -z "${TAG:-}" ] && TAG=v3.29.2
  URL="https://github.com/AlistGo/alist/releases/download/${TAG}/alist-linux-arm64.tar.gz"
  echo "    -> $URL"
  if curl -fL "$URL" -o /tmp/alist.tar.gz; then
    tar -xzf /tmp/alist.tar.gz -C "$ALIST_DIR" --strip-components=0 2>/dev/null || tar -xzf /tmp/alist.tar.gz -C "$ALIST_DIR"
    chmod +x "$ALIST_DIR"/alist* 2>/dev/null
    find "$ALIST_DIR" -maxdepth 2 -name 'alist' -type f -exec mv {} "$ALIST_DIR/alist" \; 2>/dev/null
  else
    echo "[!] AList 下载失败，可稍后手动装"
  fi
fi

if [ -x "$ALIST_DIR/alist" ]; then
  ( cd "$ALIST_DIR" && ./alist admin random 2>/dev/null | tee /root/alist-admin.txt ) || true
fi

# ---------- 6. 服务托管 ----------
if [ "$HAVE_SYSTEMD" = "1" ]; then
  echo "[+] systemd unit"
  cat > /etc/systemd/system/alist.service <<'EOF'
[Unit]
Description=AList
After=network.target
[Service]
Type=simple
WorkingDirectory=/opt/alist
ExecStart=/opt/alist/alist server
Restart=on-failure
RestartSec=5
[Install]
WantedBy=multi-user.target
EOF
  cat > /etc/systemd/system/qbittorrent-nox.service <<'EOF'
[Unit]
Description=qBittorrent-nox
After=network.target
[Service]
Type=simple
User=root
ExecStart=/usr/bin/qbittorrent-nox
Restart=on-failure
RestartSec=5
[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable --now alist qbittorrent-nox 2>/dev/null || true
else
  echo "[+] proot 模式：写 supervisor 配置"
  mkdir -p /etc/supervisor/conf.d
  cat > /etc/supervisor/conf.d/services.conf <<'EOF'
[program:sshd]
command=/usr/sbin/sshd -D
autostart=true
autorestart=true

[program:nginx]
command=/usr/sbin/nginx -g "daemon off;"
autostart=true
autorestart=true

[program:alist]
command=/opt/alist/alist server
directory=/opt/alist
autostart=true
autorestart=true

[program:qbittorrent]
command=/usr/bin/qbittorrent-nox
autostart=true
autorestart=true
EOF
  supervisorctl reread 2>/dev/null; supervisorctl update 2>/dev/null || \
    supervisord -c /etc/supervisor/supervisord.conf 2>/dev/null || true
fi

# ---------- 7. 状态汇总 ----------
IP=$(hostname -I 2>/dev/null | awk '{print $1}')
cat <<EOF

================ 完成 ================
本机 IP        : ${IP:-<用 ip a 查>}
SSH            : root@${IP:-<ip>}  端口 22（proot 下 Termux 是 8022）
nginx          : http://${IP:-<ip>}/
AList          : http://${IP:-<ip>}:5244/   （密码见 /root/alist-admin.txt）
qBittorrent    : http://${IP:-<ip>}:8080/   （4.6+ 首启动的临时密码见日志/journalctl；旧版 admin/adminadmin）
日志           : $LOG

下一步：
  1) passwd root                     改密码
  2) 把 U 盘 ext4 分区挂到 /mnt/usb   见 README 路线A 阶段3
  3) 防 OOM：echo -17 > /proc/\$(pidof sshd)/oom_score_adj
======================================
EOF
