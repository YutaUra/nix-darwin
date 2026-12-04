# 使い方: screenshot-path-to-clipboard <スクリーンショットの保存先> <状態ファイル>
# 保存先で最も新しい png のパスを、シェルで使える形（空白をエスケープ）にしてクリップボードに入れる。
# launchd の WatchPaths は 1 回の撮影で何度も起動する（隠しファイルへの書き出し → 名前の変更）ため、
# 最後に入れたパスを状態ファイルに覚えておき、新しい画像のときだけクリップボードを書き換える。
set -euo pipefail
# launchd は LANG を渡さず、ロケールが無いと printf %q が日本語のパスを UTF-8 として扱えず、
# pbcopy に空の内容が書き込まれるため、起動元に関係なく UTF-8 にする。
export LC_ALL=en_US.UTF-8

dir="$1"
state="$2"

latest=""
latest_mtime=0
shopt -s nullglob
for f in "$dir"/*.png; do
  mtime="$(stat -f %m "$f")"
  if (( mtime > latest_mtime )); then
    latest="$f"
    latest_mtime="$mtime"
  fi
done

[ -n "$latest" ] || exit 0
[ "$latest" = "$(cat "$state" 2>/dev/null || true)" ] && exit 0

printf '%q' "$latest" | pbcopy
mkdir -p "$(dirname "$state")"
printf '%s' "$latest" > "$state"
