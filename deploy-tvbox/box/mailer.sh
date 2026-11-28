#!/bin/sh
# QQ邮箱 SMTP 发信 (AUTH LOGIN via openssl 465)，支持 multipart(text+html)。
# 用法: mailer.sh "主题" "纯文本备用正文"
# 若设置了环境变量 MAIL_HTML_FILE 指向 html 文件，则发富文本；否则纯文本。
# 配置(MAIL_USER/MAIL_PASS/MAIL_TO)从 /root/config 读取。
[ -f /root/config ] && . /root/config
: "${MAIL_USER:?MAIL_USER 未配置}"
: "${MAIL_PASS:?MAIL_PASS 未配置(QQ邮箱授权码,非登录密码)}"
TO="${MAIL_TO:-$MAIL_USER}"
SUBJ="$1"
BODY="$2"
UB=$(printf "%s" "$MAIL_USER" | base64 | tr -d "\n")
PB=$(printf "%s" "$MAIL_PASS" | base64 | tr -d "\n")
ZJ=$(date +%s)$$
BOUND="==bound_${ZJ}=="

# 标准 76 列换行 + 行尾 CRLF。注意：base64 输出必须保留换行，挤成一整行会被 QQ 拒收。
b64_76() { base64 | sed 's/$/\r/'; }

{
  printf 'EHLO tbx1\r\n'; sleep 0.3
  printf 'AUTH LOGIN\r\n'; sleep 0.3
  printf '%s\r\n' "$UB"; sleep 0.3
  printf '%s\r\n' "$PB"; sleep 0.3
  printf 'MAIL FROM:<%s>\r\n' "$MAIL_USER"; sleep 0.3
  printf 'RCPT TO:<%s>\r\n' "$TO"; sleep 0.3
  printf 'DATA\r\n'; sleep 0.4

  printf 'From: %s\r\nTo: %s\r\nSubject: =?UTF-8?B?%s?=\r\nMIME-Version: 1.0\r\nDate: %s\r\n' \
    "$MAIL_USER" "$TO" "$(printf '%s' "$SUBJ" | base64 | tr -d '\n')" "$(date -R 2>/dev/null || date)"

  if [ -n "$MAIL_HTML_FILE" ] && [ -f "$MAIL_HTML_FILE" ]; then
    printf 'Content-Type: multipart/alternative; boundary="%s"\r\n\r\n' "$BOUND"
    printf -- '--%s\r\nContent-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n' "$BOUND"
    printf '%s' "$BODY" | b64_76
    printf '\r\n'
    printf -- '--%s\r\nContent-Type: text/html; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n' "$BOUND"
    cat "$MAIL_HTML_FILE" | b64_76
    printf '\r\n'
    printf -- '--%s--\r\n' "$BOUND"
  else
    printf 'Content-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n'
    printf '%s' "$BODY" | b64_76
    printf '\r\n'
  fi

  printf '.\r\nQUIT\r\n'
  sleep 0.5
} | timeout 45 openssl s_client -quiet -connect smtp.qq.com:465 -servername smtp.qq.com 2>/dev/null | grep -aiE "235|250 (OK|Mail|Mail OK|queued)|354|Authentication|550|552|554" | tail -8
