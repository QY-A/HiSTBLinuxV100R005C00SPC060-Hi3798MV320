#!/bin/sh
# 生成每日汇总 HTML 邮件。用法:
# build_mail_html.sh OUT.html "DY_STATUS" "DY_LINE" "MT_STATUS" "MT_LINE" "WS_STATUS" "WS_LINE" "HEALTH_TEXT"
OUT="$1"; DY_S="$2"; DY_L="$3"; MT_S="$4"; MT_L="$5"; WS_S="$6"; WS_L="$7"; HEALTH="$8"
NOW=$(date '+%Y年%m月%d日 %H:%M')

# 状态配色: 成功绿 / 提示蓝 / 警告橙
color(){ case "$1" in *✅*) echo "#34c759";; *ℹ️*) echo "#0071e3";; *⚠️*) echo "#ff9500";; *) echo "#8e8e93";; esac; }
DY_C=$(color "$DY_S"); MT_C=$(color "$MT_S"); WS_C=$(color "$WS_S")

# 健康文本按行转 li
HEALTH_LI=$(printf '%s' "$HEALTH" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g' | awk 'NF{print "<li>" $0 "</li>"}')

cat > "$OUT" <<HTMLEOF
<!DOCTYPE html><html><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1.0"></head>
<body style="margin:0;padding:0;background:#eef1f6;font-family:-apple-system,'PingFang SC','Microsoft YaHei',Arial,sans-serif;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#eef1f6;padding:24px 0;">
<tr><td align="center">
<table role="presentation" width="600" cellpadding="0" cellspacing="0" style="max-width:600px;width:100%;background:#ffffff;border-radius:16px;overflow:hidden;box-shadow:0 6px 28px rgba(30,50,90,0.12);">

<!-- 头图 -->
<tr><td style="background:linear-gradient(135deg,#4a6db5 0%,#5a5aa8 50%,#6d5fa0 100%);padding:34px 32px;color:#ffffff;">
  <div style="font-size:13px;opacity:.85;letter-spacing:1px;">家庭网络中枢 · 每日自动化</div>
  <div style="font-size:24px;font-weight:700;margin-top:8px;">📮 今日任务汇总</div>
  <div style="font-size:13px;opacity:.85;margin-top:6px;">$NOW</div>
</td></tr>

<!-- 三张状态卡 -->
<tr><td style="padding:26px 28px 6px;">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin-bottom:14px;border:1px solid #e6eaf1;border-left:5px solid $DY_C;border-radius:12px;background:#fafbfd;">
    <tr><td style="padding:16px 18px;">
      <div style="font-size:15px;font-weight:700;color:#1d1d1f;">🎬 抖音续火花</div>
      <div style="font-size:16px;color:$DY_C;font-weight:700;margin-top:8px;">$DY_S</div>
      <div style="font-size:13px;color:#6b7280;margin-top:6px;line-height:1.6;">$DY_L</div>
    </td></tr>
  </table>
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin-bottom:14px;border:1px solid #e6eaf1;border-left:5px solid $MT_C;border-radius:12px;background:#fafbfd;">
    <tr><td style="padding:16px 18px;">
      <div style="font-size:15px;font-weight:700;color:#1d1d1f;">💻 MT 论坛签到</div>
      <div style="font-size:16px;color:$MT_C;font-weight:700;margin-top:8px;">$MT_S</div>
      <div style="font-size:13px;color:#6b7280;margin-top:6px;line-height:1.6;">$MT_L</div>
    </td></tr>
  </table>
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin-bottom:6px;border:1px solid #e6eaf1;border-left:5px solid $WS_C;border-radius:12px;background:#fafbfd;">
    <tr><td style="padding:16px 18px;">
      <div style="font-size:15px;font-weight:700;color:#1d1d1f;">⌚ WatchStore 签到抽奖</div>
      <div style="font-size:16px;color:$WS_C;font-weight:700;margin-top:8px;">$WS_S</div>
      <div style="font-size:13px;color:#6b7280;margin-top:6px;line-height:1.6;">$WS_L</div>
    </td></tr>
  </table>
</td></tr>

<!-- 机顶盒健康 -->
<tr><td style="padding:12px 28px 8px;">
  <div style="font-size:14px;font-weight:700;color:#1d1d1f;margin:14px 0 10px;">🖥 机顶盒运行状况</div>
  <div style="background:#f3f6fb;border-radius:12px;padding:14px 18px;">
    <ul style="margin:0;padding-left:18px;font-size:13px;color:#374151;line-height:1.9;">$HEALTH_LI</ul>
  </div>
</td></tr>

<!-- 页脚 -->
<tr><td style="padding:22px 28px 30px;text-align:center;">
  <div style="font-size:12px;color:#9ca3af;">本邮件由 Hi3798MV320 电视盒子自动发送 · 请勿回复</div>
  <div style="font-size:12px;color:#9ca3af;margin-top:4px;">Powered by busybox httpd · Liquid Glass</div>
</td></tr>

</table>
</td></tr>
</table>
</body></html>
HTMLEOF
