#!/bin/bash
# InstaBox 上跑 MT 论坛签到，输出 RESULT_LINE=
cd /data/home/mt || exit 1
source .venv/bin/activate
export MT_COOKIE_FILE=/data/home/mt/mt_cookies.json PYTHONIOENCODING=utf-8
OUT=$(python mt_sign.py 2>&1)
RES=$(echo "$OUT" | grep -oE 'RESULT=[A-Z_]+.*' | head -1)
echo "$RES" > /data/home/mt/last_result.txt
echo "RESULT_LINE=$RES"
