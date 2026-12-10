#!/usr/bin/env bash
# 使い方: claude-mcp-add.sh <claude 設定ディレクトリ> <server 名> <command> [args...]
set -u

config_dir="$1"
name="$2"
shift 2

# ~/.claude の .claude.json だけ設定ディレクトリの外（~/.claude.json）にある。
if [ "$config_dir" = "$HOME/.claude" ]; then
  claude_json="$HOME/.claude.json"
else
  claude_json="$config_dir/.claude.json"
fi

# .claude.json が無い root は未起動とみなして飛ばす（claude-plugin-install.sh と同じ扱い）。
[ -f "$claude_json" ] || exit 0

jq -e --arg name "$name" '.mcpServers // {} | has($name)' "$claude_json" > /dev/null 2>&1 && exit 0

echo "Claude Code に MCP サーバーを登録します: $name ($config_dir)"
if [ "$config_dir" = "$HOME/.claude" ]; then
  # 既定の root で CLAUDE_CONFIG_DIR を明示しない理由: 明示すると .claude.json の
  # 置き場所が ~/.claude.json から ~/.claude/.claude.json に変わってしまう。
  env -u CLAUDE_CONFIG_DIR claude mcp add --scope user "$name" -- "$@" < /dev/null
else
  CLAUDE_CONFIG_DIR="$config_dir" claude mcp add --scope user "$name" -- "$@" < /dev/null
fi || echo "warning: MCP サーバー $name の登録に失敗しました（$config_dir）" >&2

# 登録の失敗で activation 全体を止めない。
exit 0
