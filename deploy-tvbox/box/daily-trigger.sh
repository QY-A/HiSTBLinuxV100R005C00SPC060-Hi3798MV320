#!/bin/sh
# 每天（RUN_AT，默认 23:40）依次触发云端任务：抖音续火花 + MT论坛签到 + WatchStore签到抽奖，
# 跑完把结果 + 机顶盒健康汇总成一封邮件。
# 任务本身跑在云端节点(InstaBox)上，盒子只当"闹钟 + 发信人"。
# 配置从 /root/config 读取。
[ -f /root/config ] && . /root/config
: "${INSTABOX_API_KEY:?INSTABOX_API_KEY 未配置}"
: "${INSTABOX_MACHINE:?INSTABOX_MACHINE 未配置}"
: "${RUN_AT:=23:40}"
LOG=/root/daily-trigger.log

run_remote() {
  curl -s -m 200 -H "X-API-Key: $INSTABOX_API_KEY" -H "Content-Type: application/json" \
    -X POST "https://api.instabox.sh/v1/machines/$INSTABOX_MACHINE/exec" \
    -d "{\"cmd\":\"bash $1\",\"timeoutSec\":180}"
}

do_all() {
  echo "[$(date '+%F %T')] ===== 每日任务开始 =====" >> $LOG

  DYRESP=$(run_remote /data/home/dy/daily_new.sh)
  DY_LINE=$(echo "$DYRESP" | grep -oE 'RESULT_LINE=[^"\\]*' | head -1 | sed 's/^RESULT_LINE=//')
  case "$(echo "$DY_LINE" | awk '{print $1}')" in
    SENT) DY_STATUS="✅ 未互动，已自动续火花";;
    SKIP) DY_STATUS="ℹ️ 今日已互动，无需发送";;
    SENDFAIL) DY_STATUS="⚠️ 未互动但发送失败";;
    AUTHFAIL) DY_STATUS="⚠️ 抖音登录失效(cookie过期)";;
    *) DY_STATUS="⚠️ 任务异常";;
  esac
  echo "[$(date '+%F %T')] DY: $DY_STATUS | $DY_LINE" >> $LOG

  MTRESP=$(run_remote /data/home/mt/daily_mt.sh)
  MT_LINE=$(echo "$MTRESP" | grep -oE 'RESULT_LINE=[^"\\]*' | head -1 | sed 's/^RESULT_LINE=//')
  case "$MT_LINE" in
    *ALREADY_SIGNED*) MT_STATUS="ℹ️ 今日已签到";;
    *SIGN_OK*) MT_STATUS="✅ 签到成功";;
    *AUTH_FAIL*) MT_STATUS="⚠️ 登录失效，请重新登录";;
    *SIGN_FAIL*) MT_STATUS="⚠️ 签到失败";;
    *) MT_STATUS="⚠️ 结果异常";;
  esac
  echo "[$(date '+%F %T')] MT: $MT_STATUS | $MT_LINE" >> $LOG

  WSRESP=$(run_remote /data/home/ws/daily_ws.sh)
  WS_LINE=$(echo "$WSRESP" | grep -oE 'RESULT_LINE=[^"\\]*' | head -1 | sed 's/^RESULT_LINE=//')
  case "$WS_LINE" in
    *AUTH_FAIL*) WS_STATUS="⚠️ 登录失效，请重新登录";;
    *PART_FAIL*) WS_STATUS="⚠️ 部分失败";;
    *OK*) WS_STATUS="✅ 已处理";;
    *) WS_STATUS="⚠️ 结果异常";;
  esac
  echo "[$(date '+%F %T')] WS: $WS_STATUS | $WS_LINE" >> $LOG

  HEALTH=$(/root/health.sh)
  /root/build_mail_html.sh /root/daily_mail.html \
    "$DY_STATUS" "$DY_LINE" "$MT_STATUS" "$MT_LINE" "$WS_STATUS" "$WS_LINE" "$HEALTH"
  TXT="【每日任务汇总】$(date '+%F %T')
◆ 抖音续火花: $DY_STATUS | $DY_LINE
◆ MT论坛签到: $MT_STATUS | $MT_LINE
◆ WatchStore: $WS_STATUS | $WS_LINE
———— 机顶盒 ————
$HEALTH"
  MAIL_HTML_FILE=/root/daily_mail.html /root/mailer.sh "每日自动化结果 $(date '+%m-%d')" "$TXT"
  echo "[$(date '+%F %T')] HTML汇总邮件已发 =====" >> $LOG
}

while true; do
  NOW=$(date +%H:%M)
  TODAY=$(date +%Y-%m-%d)
  LAST=$(cat /root/daily-trigger.last 2>/dev/null)
  if [ "$NOW" = "$RUN_AT" ] && [ "$LAST" != "$TODAY" ]; then
    do_all
    echo "$TODAY" > /root/daily-trigger.last
  fi
  sleep 30
done
