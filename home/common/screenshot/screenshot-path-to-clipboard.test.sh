#!/usr/bin/env bash
# screenshot-path-to-clipboard.sh のテスト。pbcopy は代役に差し替え、本物のクリップボードは触らない。
# assert の条件は eval で後から展開させるため、意図してシングルクォートで渡している。
# shellcheck disable=SC2016
set -u
script="$(cd "$(dirname "$0")" && pwd)/screenshot-path-to-clipboard.sh"
fail=0
assert() { if eval "$2"; then echo "ok   - $1"; else echo "FAIL - $1"; fail=1; fi; }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/shots"
cat >"$tmp/bin/pbcopy" <<EOF
#!/usr/bin/env bash
cat >"$tmp/clipboard"
echo x >>"$tmp/copies"
EOF
chmod +x "$tmp/bin/pbcopy"
run() { PATH="$tmp/bin:$PATH" bash "$script" "$tmp/shots" "$tmp/state"; }

run
assert "画像が無ければ何もしない" '[ ! -e "$tmp/clipboard" ]'

touch -t 202612042100 "$tmp/shots/old shot.png"
touch -t 202612042134 "$tmp/shots/スクリーンショット 2026-12-04 21.34.15.png"
touch -t 202612042140 "$tmp/shots/memo.txt"
run
assert "最も新しい png のパスを、空白をエスケープしてクリップボードに入れる" \
  '[ "$(cat "$tmp/clipboard")" = "$tmp/shots/スクリーンショット\\ 2026-12-04\\ 21.34.15.png" ]'

run
assert "同じ画像なら 2 回目はクリップボードを書き換えない" '[ "$(wc -l <"$tmp/copies" | tr -d " ")" = 1 ]'

touch -t 202612042150 "$tmp/shots/next.png"
run
assert "新しい画像ができたら、そのパスに書き換える" '[ "$(cat "$tmp/clipboard")" = "$tmp/shots/next.png" ]'

exit $fail
