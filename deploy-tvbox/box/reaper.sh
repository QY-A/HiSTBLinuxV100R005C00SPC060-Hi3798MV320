#!/bin/sh
# PID1 reaper: 用 dash/sh 当 PID1 时，它不会自动回收孤儿进程，僵尸会堆积。
# 本脚本作为 PID1 反复 wait，回收所有孤儿/僵尸。
# 注：不要 trap CHLD（会干扰 wait 收到信号，反而不回收）。
while :; do
  wait
  sleep 2
done
