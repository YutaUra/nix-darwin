#!/usr/bin/env bash
# 使い方: devtools-linux-pc [開発サーバーのポート...]
set -euo pipefail

chrome_port=9222
# 9222 にしない理由: linux-pc では playwright-cli 用の headless Chromium が使っている。
# home/linux-pc/default.nix の browserUrl と揃える。
linux_pc_port=9333
profile_dir="$HOME/Library/Application Support/Google/Chrome-Agent"
timeout_sec="${DEVTOOLS_CHROME_TIMEOUT_SEC:-15}"

is_chrome_up() {
  curl -fs --max-time 1 "http://127.0.0.1:$chrome_port/json/version" > /dev/null 2>&1
}

wait_for_chrome() {
  local _
  for _ in $(seq "$((timeout_sec * 5))"); do
    is_chrome_up && return 0
    sleep 0.2
  done
  return 1
}

forwards=(-R "127.0.0.1:$linux_pc_port:127.0.0.1:$chrome_port")
for port in "$@"; do
  if [[ ! "$port" =~ ^[0-9]+$ ]]; then
    echo "使い方: devtools-linux-pc [開発サーバーのポート...]" >&2
    exit 2
  fi
  # 転送先を 127.0.0.1 にしない理由: IPv6 の ::1 だけで待ち受ける開発サーバーにも届かせるため。
  forwards+=(-L "$port:localhost:$port")
done

if ! is_chrome_up; then
  # 普段の profile を使わない理由: 接続中は linux-pc のどのプロセスからもこの Chrome を操作でき、
  # 普段のログイン状態まで渡ってしまう。Chrome も既定の profile では debugging port を開かない。
  open -na "Google Chrome" --args \
    "--user-data-dir=$profile_dir" \
    "--remote-debugging-port=$chrome_port" \
    --no-first-run \
    --no-default-browser-check
  if ! wait_for_chrome; then
    echo "Chrome の $chrome_port 番が ${timeout_sec} 秒以内に応答しません。同じ profile の Chrome が開いていれば終了してください: $profile_dir" >&2
    exit 1
  fi
fi

echo "linux-pc から Mac の Chrome を操作できます。Ctrl-C で切断します。" >&2
# ~/.ssh/config の RemoteForward にしない理由: linux-pc に ssh するたびに Chrome の操作権を渡してしまうため。
exec ssh -N \
  -o ExitOnForwardFailure=yes \
  -o ServerAliveInterval=30 \
  "${forwards[@]}" \
  linux-pc
