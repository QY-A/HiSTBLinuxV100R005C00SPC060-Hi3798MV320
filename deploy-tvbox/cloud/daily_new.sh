#!/bin/bash
# 每晚主控：检测好友今日是否互动 → 没互动才发。结果写 last_result.txt 供机顶盒读取
cd /data/home/dy || exit 1
source .venv/bin/activate
export DOUYIN_COOKIE="$(cat cookie-min.json)"
export HEADLESS=true
export PYTHONIOENCODING=utf-8
rm -f artifacts/run.lock 2>/dev/null

RESULT=""
# 1) 检测
echo "[$(date '+%F %T')] 检测中..." >> /data/home/dy/streak.log
CHECK=$(cd /data/home/dy && python streak_check.py 2>&1)
echo "$CHECK" >> /data/home/dy/streak.log
STATUS=$(echo "$CHECK" | grep '^STATUS=' | cut -d= -f2)
TIME=$(echo "$CHECK" | grep '^TIME=' | cut -d= -f2)
STREAK=$(echo "$CHECK" | grep '^STREAK=' | cut -d= -f2)

case "$STATUS" in
  INTERACTED)
    RESULT="SKIP 今日已互动(时间:$TIME 火花:${STREAK}天) 不发送"
    ;;
  NO_INTERACT)
    echo "[$(date '+%F %T')] 今日未互动，发送兜底..." >> /data/home/dy/streak.log
    SEND=$(cd /data/home/dy && python run.py 2>&1)
    echo "$SEND" >> /data/home/dy/streak.log
    if echo "$SEND" | grep -qE '发送成功: [1-9]|成功 1'; then
      RESULT="SENT 今日未互动(上次:$TIME) 已发送兜底续火花"
    else
      RESULT="SENDFAIL 检测未互动但发送失败，见 streak.log"
    fi
    ;;
  AUTH_FAIL|*)
    RESULT="AUTHFAIL cookie失效或私信页加载失败($STATUS) 需重新登录"
    ;;
esac

echo "$RESULT" > /data/home/dy/last_result.txt
echo "[$(date '+%F %T')] DONE: $RESULT" >> /data/home/dy/streak.log
echo "RESULT_LINE=$RESULT"
