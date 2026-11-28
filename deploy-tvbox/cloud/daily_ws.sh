#!/bin/bash
cd /data/home/ws || exit 1
export WS_TOKEN_FILE=/data/home/ws/ws_token.txt PYTHONIOENCODING=utf-8
OUT=$(python3 ws_auto.py 2>&1)
RES=$(echo "$OUT" | grep -oE 'RESULT=[A-Z_].*' | head -1)
echo "$RES" > /data/home/ws/last_result.txt
echo "RESULT_LINE=$RES"
