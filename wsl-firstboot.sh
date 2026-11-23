#!/bin/bash
# ============================================================
#  wsl-firstboot.sh
#  Ubuntu Base 导入 WSL 后的首次配置
#  由 04-import-ubuntu-mirror.ps1 自动调用（root 身份）
#
#  用法：
#     bash wsl-firstboot.sh [新用户名]
# ============================================================
set -uo pipefail

NEWUSER="${1:-dev}"
LOG=/root/firstboot.log
exec > >(tee -a "$LOG") 2>&1

echo "=================================================="
echo "  WSL 首次配置   $(date)"
echo "  新用户: $NEWUSER"
echo "=================================================="

# ---------- 1. 换源 ----------
echo ""
echo "[1] 换清华源"
CODENAME=$(. /etc/os-release && echo "${VERSION_CODENAME:-jammy}")
echo "  codename = $CODENAME"

cat > /etc/apt/sources.list <<EOF
deb https://mirrors.tuna.tsinghua.edu.cn/ubuntu/ $CODENAME main restricted universe multiverse
deb https://mirrors.tuna.tsinghua.edu.cn/ubuntu/ $CODENAME-updates main restricted universe multiverse
deb https://mirrors.tuna.tsinghua.edu.cn/ubuntu/ $CODENAME-backports main restricted universe multiverse
deb https://mirrors.tuna.tsinghua.edu.cn/ubuntu/ $CODENAME-security main restricted universe multiverse
EOF
echo "  已写入"

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq || echo "  [!] update 有告警，继续"

# ---------- 2. 基础包 ----------
echo ""
echo "[2] 安装基础包"
apt-get install -y --no-install-recommends \
  sudo adduser passwd ca-certificates curl wget git \
  locales tzdata vim less procps iproute2 net-tools \
  apt-utils gnupg2 || echo "  [!] 部分失败，继续"

# ---------- 3. 时区与语言 ----------
echo ""
echo "[3] 时区 / 语言"
ln -sf /usr/share/zoneinfo/Asia/Shanghai /etc/localtime
echo "Asia/Shanghai" > /etc/timezone
sed -i 's/^# *zh_CN.UTF-8/zh_CN.UTF-8/' /etc/locale.gen 2>/dev/null || true
sed -i 's/^# *en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen 2>/dev/null || true
locale-gen 2>/dev/null || true
echo "  完成"

# ---------- 4. 建用户 ----------
echo ""
echo "[4] 创建用户 $NEWUSER"
if id "$NEWUSER" >/dev/null 2>&1; then
  echo "  用户已存在，跳过"
else
  adduser --disabled-password --gecos "" --shell /bin/bash "$NEWUSER"
  echo "  已创建（无密码，下面设）"
fi
usermod -aG sudo "$NEWUSER" 2>/dev/null || true
echo "  已加入 sudo 组"

# 免密 sudo（WSL 常见做法，方便但注意安全）
echo "$NEWUSER ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/90-wsl-$NEWUSER
chmod 440 /etc/sudoers.d/90-wsl-$NEWUSER
echo "  已配置免密 sudo"

# 设密码
echo ""
echo "  请为 $NEWUSER 设置密码（输入时不显示）："
passwd "$NEWUSER" || echo "  [!] 设密码失败，可稍后手动 passwd $NEWUSER"

# ---------- 5. wsl.conf ----------
echo ""
echo "[5] 写 /etc/wsl.conf"
cat > /etc/wsl.conf <<EOF
[user]
default=$NEWUSER

[boot]
systemd=true

[interop]
enabled=true
appendWindowsPath=true

[automount]
enabled=true
root=/mnt/
options="metadata,umask=22,fmask=11"

[network]
generateResolvConf=true
EOF
echo "  已写入（默认用户=$NEWUSER，systemd 已开）"

# ---------- 6. DNS ----------
echo ""
echo "[6] 检查 DNS"
cat /etc/resolv.conf 2>/dev/null | head -3 || echo "  (空，WSL 会自动生成)"

# ---------- 7. 验证 ----------
echo ""
echo "[7] 验证"
echo "  发行版: $(. /etc/os-release && echo $PRETTY_NAME)"
echo "  架构  : $(dpkg --print-architecture)"
echo "  内核  : $(uname -r)"
echo "  用户  : $NEWUSER (uid=$(id -u $NEWUSER))"
for c in git curl wget vim sudo; do
  printf "  %-6s %s\n" "$c" "$(command -v $c || echo 缺失)"
done

cat <<EOF

==================================================
  完成。

  在 Windows PowerShell 里执行：
      wsl --terminate Ubuntu-22.04
      wsl -d Ubuntu-22.04

  应该直接以 $NEWUSER 身份登录。

  然后装编译环境：
      bash /mnt/c/Users/$(ls /mnt/c/Users 2>/dev/null | grep -i -m1 "$(echo $NEWUSER)" || echo '你的Windows用户名')/Desktop/dsh/tbx1-2e-linux-server/02-setup-build-env.sh

  日志：$LOG
==================================================
EOF
