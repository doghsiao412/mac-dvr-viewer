#!/bin/sh
# 在 Linux NAS（例如群暉）背景執行模擬 DVR；不需要 root，也不用安裝套件。
#
# 用法：sh serve-nas.sh start | stop | status
#
# 開機自動啟動（群暉）：控制台 → 任務排程 → 新增 → 觸發的任務 → 使用者定義的指令碼，
# 事件選「開機」、使用者選自己的帳號，指令碼填：sh ~/demo-dvr/serve-nas.sh start
set -eu
cd "$(dirname "$0")"
port="${DEMO_DVR_PORT:-8090}"
host="${DEMO_DVR_HOST:-0.0.0.0}"
umask 077
mkdir -p local
pidfile=local/demo.pid

running() {
  [ -f "$pidfile" ] && pid="$(cat "$pidfile")" && [ -n "$pid" ] \
    && tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -q demo_dvr.py
}

case "${1:-}" in
  start)
    if running; then echo "已經在執行（$pid）"; exit 0; fi
    [ -f local/scenes/ch6-sub.dat ] || { echo "找不到合成影像 local/scenes，請先從 Mac 複製過來"; exit 1; }
    nohup python3 -B demo_dvr.py --host "$host" --port "$port" > local/demo.log 2>&1 < /dev/null &
    echo $! > "$pidfile"
    sleep 1
    if running; then echo "已啟動（Port $port）"; else echo "啟動失敗："; tail -5 local/demo.log; exit 1; fi ;;
  stop)
    if running; then kill "$pid"; echo "已停止"; else echo "沒有在執行"; fi
    rm -f "$pidfile" ;;
  status)
    if running; then echo "執行中（$pid，Port $port）"; else echo "沒有在執行"; fi ;;
  *) echo "用法：sh serve-nas.sh start | stop | status"; exit 2 ;;
esac
