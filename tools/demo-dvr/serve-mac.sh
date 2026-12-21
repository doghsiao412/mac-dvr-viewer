#!/bin/zsh
# 在家裡的 Mac 上對外提供模擬 DVR（給 App Store 審查用）。
#
# 用法：tools/demo-dvr/serve-mac.sh            對區網與外網提供服務（路由器要先設定轉發）
#       tools/demo-dvr/serve-mac.sh --local    只限本機，測試用
#
# 執行期間會防止 Mac 閒置睡眠；按 Control-C 或關掉這個終端機視窗就停止。
# 筆電蓋上螢幕仍會睡眠，審查期間請保持打開並接上電源。
set -eu
cd "$(dirname "$0")"
port="${DEMO_DVR_PORT:-8090}"
host=0.0.0.0
[[ "${1:-}" == "--local" ]] && host=127.0.0.1

if lsof -nP -iTCP:$port -sTCP:LISTEN >/dev/null 2>&1; then
  print "✖ Port $port 已經有程式在用（可能模擬 DVR 已經開著）"; exit 1
fi
if [[ ! -f local/scenes/ch6-sub.dat ]]; then
  print "■ 第一次執行：產生合成影像（約 20 秒）"
  tmp="$(mktemp -d)"
  swiftc -O -swift-version 5 make-scenes.swift -o "$tmp/make-scenes"
  "$tmp/make-scenes" local/scenes >/dev/null
  rm -rf "$tmp"
fi

if [[ "$host" == 0.0.0.0 ]]; then
  iface="$(route -n get default 2>/dev/null | awk '/interface:/{print $2}')"
  lan="$(ipconfig getifaddr "${iface:-en0}" 2>/dev/null || print 查不到)"
  print "■ 路由器轉發：外部 TCP $port → $lan 的 TCP $port"
  print "■ 區網內測試：App 的位址填 $lan，網頁 Port 填 $port"
  print "■ 帳號密碼在 $PWD/local/credentials.json（請勿貼到公開的地方）"
fi
exec caffeinate -is /usr/bin/python3 -B demo_dvr.py --host "$host" --port "$port"
