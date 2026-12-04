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
# 実機の pbcopy は、ロケールが UTF-8 でないと日本語を含む入力を受け付けず、空の内容を書き込む。
# 代役もそれに合わせる（LANG を渡さない launchd から起動したときに、実機で起きた）。
cat >"$tmp/bin/pbcopy" <<'EOF'
#!/usr/bin/env bash
locale="${LC_ALL:-${LC_CTYPE:-${LANG:-}}}"
if [[ "$locale" == *UTF-8* ]]; then cat >"$PBCOPY_OUT"; else cat >/dev/null; : >"$PBCOPY_OUT"; fi
echo x >>"$PBCOPY_COUNT"
EOF
chmod +x "$tmp/bin/pbcopy"
export PBCOPY_OUT="$tmp/clipboard" PBCOPY_COUNT="$tmp/copies"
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

# launchd は LANG を渡さない。実機ではロケールが無いと pbcopy に空の内容が書き込まれた。
rm -f "$tmp/state" "$tmp/clipboard"
touch -t 202612042200 "$tmp/shots/スクリーンショット 2026-12-04 22.00.00.png"
env -i PATH="$tmp/bin:/usr/bin:/bin" PBCOPY_OUT="$tmp/clipboard" PBCOPY_COUNT="$tmp/copies" "$(command -v bash)" "$script" "$tmp/shots" "$tmp/state"
assert "LANG が無い環境（launchd）でも、空白だけをエスケープした UTF-8 のパスを入れる" \
  '[ "$(cat "$tmp/clipboard")" = "$tmp/shots/スクリーンショット\\ 2026-12-04\\ 22.00.00.png" ]'

exit $fail
