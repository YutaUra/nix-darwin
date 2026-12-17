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
EOF
  chmod +x "$dir/bin/"*
}

run() {
  out="$(PATH="$dir/bin:$PATH" HOME="$dir/home" DEVTOOLS_CHROME_TIMEOUT_SEC=1 bash "$script" "$@" 2>&1)"
  code=$?
}

new_case chrome-stopped
run
assert "Chrome が止まっていれば Agent 用 profile で起動する" \
  '[ $code -eq 0 ] && grep -qxF -- "--user-data-dir=$dir/home/Library/Application Support/Google/Chrome-Agent" "$dir/open-args" && grep -qxF -- "--remote-debugging-port=9222" "$dir/open-args"'
assert "linux-pc の loopback の 9333 番を Mac の Chrome につなぐ" \
  'grep -qxF -- "127.0.0.1:9333:127.0.0.1:9222" "$dir/ssh-args" && [ "$(tail -n1 "$dir/ssh-args")" = linux-pc ]'
assert "転送できないときは接続したままにせず終了する" \
  'grep -qxF -- "ExitOnForwardFailure=yes" "$dir/ssh-args"'

new_case chrome-running
touch "$dir/up"
run
assert "Chrome が起動済みなら再利用する" '[ $code -eq 0 ] && [ ! -e "$dir/open-args" ] && [ -e "$dir/ssh-args" ]'

new_case dev-server
touch "$dir/up"
run 3000 5173
assert "指定したポートの開発サーバーを Mac の localhost で開ける" \
  '[ $code -eq 0 ] && grep -qxF -- "3000:localhost:3000" "$dir/ssh-args" && grep -qxF -- "5173:localhost:5173" "$dir/ssh-args"'

new_case invalid-port
touch "$dir/up"
run abc
assert "ポート番号でない引数は使い方を示して接続しない" \
  '[ $code -eq 2 ] && [[ "$out" == *使い方* ]] && [ ! -e "$dir/ssh-args" ]'

new_case chrome-hangs
touch "$dir/chrome-hangs"
run
assert "Chrome が応答しなければ接続せずエラーにする" \
  '[ $code -eq 1 ] && [[ "$out" == *応答しません* ]] && [ ! -e "$dir/ssh-args" ]'

[ "$failures" -eq 0 ]
