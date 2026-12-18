#!/usr/bin/env bash
# 使い方: claude-plugin-install.sh <claude 設定ディレクトリ> <plugin@marketplace>...
set -u

config_dir="$1"
shift

# plugins/ が無い設定ディレクトリは一度も Claude Code を起動していない root とみなす。
# そこで install すると marketplace 未登録の失敗が毎回の switch で並ぶだけなので飛ばす。
[ -d "$config_dir/plugins" ] || exit 0

installed_json="$config_dir/plugins/installed_plugins.json"
marketplaces_json="$config_dir/plugins/known_marketplaces.json"

is_installed() {
  [ -f "$installed_json" ] \
    && jq -e --arg id "$1" '(.plugins[$id] // []) | length > 0' "$installed_json" > /dev/null 2>&1
}

is_marketplace_known() {
  [ -f "$marketplaces_json" ] \
    && jq -e --arg name "${1#*@}" 'has($name)' "$marketplaces_json" > /dev/null 2>&1
}

# settings.json の extraKnownMarketplaces に宣言された、marketplace add に渡す source。
# 宣言だけに任せない理由: 宣言が登録になるのは Claude Code を対話起動したときなので、
# marketplace を足した直後の switch では plugin が入らず、次の起動と switch まで遅れる。
declared_source() {
  jq -r --arg name "${1#*@}" '
    .extraKnownMarketplaces[$name].source // empty
    | if .source == "github" then .repo elif .source == "git" or .source == "url" then .url else empty end
  ' "$config_dir/settings.json" 2> /dev/null
}

# 宣言も登録も無い marketplace は飛ばす。install は必ず失敗し、毎回の switch で警告が並ぶだけになるため。
missing=()
to_register=()
for plugin_id in "$@"; do
  is_installed "$plugin_id" && continue
  if ! is_marketplace_known "$plugin_id"; then
    source="$(declared_source "$plugin_id")"
    [ -n "$source" ] || continue
    to_register+=("${plugin_id#*@}=$source")
  fi
  missing+=("$plugin_id")
done
[ "${#missing[@]}" -gt 0 ] || exit 0

run_claude() {
  if [ "$config_dir" = "$HOME/.claude" ]; then
    # 既定の root で CLAUDE_CONFIG_DIR を明示しない理由: 明示すると .claude.json の
    # 置き場所が ~/.claude.json から ~/.claude/.claude.json に変わってしまう。
    env -u CLAUDE_CONFIG_DIR claude "$@" < /dev/null
  else
    CLAUDE_CONFIG_DIR="$config_dir" claude "$@" < /dev/null
  fi
}

# claude plugin install は settings.json も書き換えるが、home-manager の settings.json は
# nix store への読み取り専用 symlink で EACCES になる。install 中だけ実ファイルに差し替え、
# 書かれる enabledPlugins は Nix の宣言と同じなので、終了時に symlink へ戻して捨てる。
settings="$config_dir/settings.json"
if [ -L "$settings" ]; then
  settings_target="$(readlink "$settings")"
  writable_copy="$(mktemp "$config_dir/settings.json.XXXXXX")"
  cat "$settings" > "$writable_copy"
  trap 'rm -f "$settings"; ln -s "$settings_target" "$settings"' EXIT
  mv -f "$writable_copy" "$settings"
fi

failed_marketplaces=" "
for entry in "${to_register[@]}"; do
  name="${entry%%=*}"
  echo "Claude Code の marketplace を登録します: $name ($config_dir)"
  run_claude plugin marketplace add "${entry#*=}" || {
    echo "warning: Claude Code の marketplace $name の登録に失敗しました（$config_dir）" >&2
    failed_marketplaces+="$name "
  }
done

for plugin_id in "${missing[@]}"; do
  [[ "$failed_marketplaces" == *" ${plugin_id#*@} "* ]] && continue
  echo "Claude Code plugin を install します: $plugin_id ($config_dir)"
  # -y を付けない理由: marketplace 側が宣言したコマンドを確認なしに実行する許可になるため。
  # そうした plugin は失敗させ、手で /plugin install してもらう。
  run_claude plugin install "$plugin_id" \
    || echo "warning: Claude Code plugin $plugin_id の install に失敗しました（$config_dir）" >&2
done

# install の失敗で activation 全体を止めない（VPN 未接続などで次回に回せばよいため）。
exit 0
