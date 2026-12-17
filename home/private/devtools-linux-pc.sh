#!/usr/bin/env bash
set -euo pipefail

chrome_port=9222
# 9222 にしない理由: linux-pc では playwright-cli 用の headless Chromium が使っている。
# home/linux-pc/default.nix の browserUrl、hosts/linux-pc/configuration.nix の permitlisten と揃える。
linux_pc_port=9333
profile_dir="$HOME/Library/Application Support/Google/Chrome-Agent"
timeout_sec="${DEVTOOLS_CHROME_TIMEOUT_SEC:-15}"
check_interval_sec="${DEVTOOLS_CHECK_INTERVAL_SEC:-5}"

is_chrome_up() {
  curl -fs --max-time 1 "http://127.0.0.1:$chrome_port/json/version" > /dev/null 2>&1
}

is_agent_chrome() {
  local pid command
  pid="$(lsof -nP -t -iTCP:"$chrome_port" -sTCP:LISTEN)" || return 1
  command="$(ps -ww -o command= -p "$pid")" || return 1
  [[ "$command " == *"--user-data-dir=$profile_dir "* ]]
}

wait_for_chrome() {
  local _
  for _ in $(seq "$((timeout_sec * 5))"); do
    is_chrome_up && return 0
    sleep 0.2
  done
  return 1
}

if ! is_chrome_up; then
  # 普段の profile を使わない理由: 接続中は linux-pc からこの Chrome を操作でき、普段のログイン状態まで渡ってしまう。
  # Chrome も既定の profile では debugging port を開かない。
  open -gna "Google Chrome" --args \
    "--user-data-dir=$profile_dir" \
    "--remote-debugging-port=$chrome_port" \
    --no-first-run \
    --no-default-browser-check
  if ! wait_for_chrome; then
    echo "Chrome の $chrome_port 番が ${timeout_sec} 秒以内に応答しません。同じ profile の Chrome が開いていれば終了してください: $profile_dir" >&2
    exit 1
  fi
fi

if ! is_agent_chrome; then
  echo "$chrome_port 番を使っているのが Agent 用 profile の Chrome だと確認できないため、接続しません。lsof -nP -iTCP:$chrome_port -sTCP:LISTEN で確かめてください。" >&2
  exit 1
fi

# ~/.ssh/config（1Password の鍵）を使わない理由: 再接続のたびに Touch ID の承認が要り、無人でつなぎ直せないため。
ssh -F none -N \
  -i "$HOME/.ssh/id_ed25519" \
  -o IdentityAgent=none \
  -o BatchMode=yes \
  -o ConnectTimeout=10 \
  -o ExitOnForwardFailure=yes \
  -o ServerAliveInterval=15 \
  -R "127.0.0.1:$linux_pc_port:127.0.0.1:$chrome_port" \
  devtools-tunnel@linux-pc &
ssh_pid=$!
trap 'kill "$ssh_pid" 2> /dev/null || true' EXIT
trap 'exit 1' TERM INT

# ssh を exec して任せない理由: Agent 用の Chrome が終了した後に別の Chrome が同じポートを開くと、そちらを渡してしまうため。
while kill -0 "$ssh_pid" 2> /dev/null && is_agent_chrome; do
  sleep "$check_interval_sec"
done
exit 1
