#!/usr/bin/env bash
# 実行: bash home/private/devtools-linux-pc.test.sh
set -u

script="$(cd "$(dirname "$0")" && pwd)/devtools-linux-pc.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failures=0

assert() {
  if eval "$2"; then
    echo "ok - $1"
  else
    echo "not ok - $1"
    failures=$((failures + 1))
  fi
}

new_case() {
  dir="$tmp/$1"
  mkdir -p "$dir/bin"
  cat > "$dir/bin/curl" <<EOF
#!/usr/bin/env bash
[ -e "$dir/up" ]
EOF
  cat > "$dir/bin/open" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$dir/open-args"
[ -e "$dir/chrome-hangs" ] || touch "$dir/up"
EOF
  cat > "$dir/bin/ssh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$dir/ssh-args"
echo "\$\$" > "$dir/ssh-pid"
[ ! -e "$dir/ssh-stays" ] || exec sleep 20
EOF
  cat > "$dir/bin/lsof" <<EOF
#!/usr/bin/env bash
echo 4242
EOF
  cat > "$dir/bin/ps" <<EOF
#!/usr/bin/env bash
cat "$dir/chrome-command"
EOF
  echo "Google Chrome --user-data-dir=$dir/home/Library/Application Support/Google/Chrome-Agent --remote-debugging-port=9222" > "$dir/chrome-command"
  chmod +x "$dir/bin/"*
}

run() {
  out="$(PATH="$dir/bin:$PATH" HOME="$dir/home" DEVTOOLS_CHROME_TIMEOUT_SEC=1 DEVTOOLS_CHECK_INTERVAL_SEC=0.2 timeout 10 bash "$script" 2>&1)"
  code=$?
}

new_case chrome-stopped
run
assert "Chrome が止まっていれば Agent 用 profile で起動する" \
  'grep -qxF -- "--user-data-dir=$dir/home/Library/Application Support/Google/Chrome-Agent" "$dir/open-args" && grep -qxF -- "--remote-debugging-port=9222" "$dir/open-args"'
assert "linux-pc の loopback の 9333 番を Mac の Chrome につなぐ" \
  'grep -qxF -- "127.0.0.1:9333:127.0.0.1:9222" "$dir/ssh-args" && [ "$(tail -n1 "$dir/ssh-args")" = devtools-tunnel@linux-pc ]'
assert "転送できないときは接続したままにせず終了する" \
  'grep -qxF -- "ExitOnForwardFailure=yes" "$dir/ssh-args"'
assert "承認や入力を求めずに接続する" \
  'grep -qxF -- "BatchMode=yes" "$dir/ssh-args" && grep -qxF -- "IdentityAgent=none" "$dir/ssh-args"'
assert "接続が切れたら launchd に起動し直させるため終了する" '[ $code -eq 1 ]'

new_case chrome-running
touch "$dir/up"
run
assert "Chrome が起動済みなら再利用する" '[ ! -e "$dir/open-args" ] && [ -e "$dir/ssh-args" ]'

new_case other-profile
touch "$dir/up"
echo "Google Chrome --remote-debugging-port=9222" > "$dir/chrome-command"
run
assert "Agent 用ではない Chrome がポートを使っていれば接続せずエラーにする" \
  '[ $code -eq 1 ] && [[ "$out" == *"Agent 用"* ]] && [ ! -e "$dir/ssh-args" ]'

new_case chrome-replaced
touch "$dir/up" "$dir/ssh-stays"
(sleep 1; echo "Google Chrome --remote-debugging-port=9222" > "$dir/chrome-command") &
run
assert "接続中に Agent 用の Chrome が終了したらトンネルも閉じる" \
  '[ $code -eq 1 ] && ! kill -0 "$(cat "$dir/ssh-pid")" 2>/dev/null'

new_case chrome-hangs
touch "$dir/chrome-hangs"
run
assert "Chrome が応答しなければ接続せずエラーにする" \
  '[ $code -eq 1 ] && [[ "$out" == *応答しません* ]] && [ ! -e "$dir/ssh-args" ]'

[ "$failures" -eq 0 ]
