#!/usr/bin/env bash
# claude-plugin-install.sh のテスト。使い方: bash test-claude-plugin-install.sh
# assert は条件を文字列で受け取り eval する（同じディレクトリの他のテストと同じ書き方）。
# shellcheck disable=SC2016,SC2034
set -u
script="$(cd "$(dirname "$0")" && pwd)/claude-plugin-install.sh"
fail=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

assert() {
  if eval "$2"; then echo "ok   - $1"; else echo "FAIL - $1"; fail=1; fi
}

# 本物の claude の代わりに、呼ばれた引数を記録し、登録・インストールの状態だけを書き換える。
mkdir -p "$tmp/bin"
cat > "$tmp/bin/claude" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins"
[ -w "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" ] || { echo "settings.json is read-only" >&2; exit 1; }
case "$1 $2 $3" in
  "plugin marketplace add")
    [ "$4" = "broken/repo" ] && exit 1
    name="${4##*/}"
    jq --arg n "$name" '. + {($n): {}}' "$dir/known_marketplaces.json" > "$dir/k.tmp" && mv "$dir/k.tmp" "$dir/known_marketplaces.json" ;;
  "plugin install "*)
    jq --arg id "$3" '.plugins[$id] = [{}]' "$dir/installed_plugins.json" > "$dir/i.tmp" && mv "$dir/i.tmp" "$dir/installed_plugins.json" ;;
esac
EOF
chmod +x "$tmp/bin/claude"

setup() {
  export HOME="$tmp/home-$1" CALLS="$tmp/calls-$1"
  mkdir -p "$HOME/.claude/plugins" "$tmp/store-$1"
  : > "$CALLS"
  echo '{}' > "$HOME/.claude/plugins/known_marketplaces.json"
  echo '{"plugins":{}}' > "$HOME/.claude/plugins/installed_plugins.json"
  cat > "$tmp/store-$1/settings.json" <<'EOF'
{"extraKnownMarketplaces": {
  "slack": {"source": {"source": "github", "repo": "slackapi/slack"}},
  "broken": {"source": {"source": "github", "repo": "broken/repo"}}
}}
EOF
  ln -s "$tmp/store-$1/settings.json" "$HOME/.claude/settings.json"
}

run() { PATH="$tmp/bin:$PATH" bash "$script" "$HOME/.claude" "$@" 2>&1; }

setup declared
run "slack@slack" > /dev/null
assert "宣言済みで未登録の marketplace は、先に登録してから plugin を入れる" \
  '[ "$(cat "$CALLS")" = "$(printf "plugin marketplace add slackapi/slack\nplugin install slack@slack")" ]'
assert "終わったら settings.json を元の symlink に戻す" \
  '[ "$(readlink "$HOME/.claude/settings.json")" = "$tmp/store-declared/settings.json" ]'

setup undeclared
run "other@nowhere" > /dev/null
assert "宣言されていない marketplace の plugin は飛ばす" '[ ! -s "$CALLS" ]'

setup installed
jq '.plugins["slack@slack"] = [{}]' "$HOME/.claude/plugins/installed_plugins.json" > "$tmp/i" && mv "$tmp/i" "$HOME/.claude/plugins/installed_plugins.json"
echo '{"slack":{}}' > "$HOME/.claude/plugins/known_marketplaces.json"
run "slack@slack" > /dev/null
assert "インストール済みなら claude を呼ばない" '[ ! -s "$CALLS" ]'

setup broken
out=$(run "x@broken" "slack@slack")
assert "marketplace の登録に失敗したら、その plugin は入れずに警告し、ほかは続ける" \
  '! grep -q "install x@broken" "$CALLS" && grep -q "install slack@slack" "$CALLS" && [[ "$out" == *"warning"* ]]'

exit $fail
