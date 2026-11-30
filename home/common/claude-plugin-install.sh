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

# 未登録の marketplace を飛ばす理由: install は必ず失敗し、毎回の switch で警告が並ぶだけになる。
# marketplace の登録は Claude Code の対話起動時（extraKnownMarketplaces）か手作業に任せる。
is_marketplace_known() {
  [ -f "$marketplaces_json" ] \
    && jq -e --arg name "${1#*@}" 'has($name)' "$marketplaces_json" > /dev/null 2>&1
}

missing=()
for plugin_id in "$@"; do
  is_installed "$plugin_id" && continue
  is_marketplace_known "$plugin_id" || continue
  missing+=("$plugin_id")
done
[ "${#missing[@]}" -gt 0 ] || exit 0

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

for plugin_id in "${missing[@]}"; do
  echo "Claude Code plugin を install します: $plugin_id ($config_dir)"
  # -y を付けない理由: marketplace 側が宣言したコマンドを確認なしに実行する許可になるため。
  # そうした plugin は失敗させ、手で /plugin install してもらう。
  if [ "$config_dir" = "$HOME/.claude" ]; then
    # 既定の root で CLAUDE_CONFIG_DIR を明示しない理由: 明示すると .claude.json の
    # 置き場所が ~/.claude.json から ~/.claude/.claude.json に変わってしまう。
    env -u CLAUDE_CONFIG_DIR claude plugin install "$plugin_id" < /dev/null
  else
    CLAUDE_CONFIG_DIR="$config_dir" claude plugin install "$plugin_id" < /dev/null
  fi || echo "warning: Claude Code plugin $plugin_id の install に失敗しました（$config_dir）" >&2
done

# install の失敗で activation 全体を止めない（VPN 未接続などで次回に回せばよいため）。
exit 0
