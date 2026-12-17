#!/usr/bin/env bash
# TRIAGE_* に既定値を置かない理由: 対象の名前を、公開しているこのリポジトリに書かないため。
set -euo pipefail

completed_marker=TRIAGE_COMPLETED

cd "$TRIAGE_CHECKOUT"
git fetch --quiet --prune origin
git checkout --quiet --force --detach "$TRIAGE_REF"
git clean --quiet -ffdx

if [ ! -f "$TRIAGE_SETTINGS" ]; then
  echo "操作を制限する設定が無いため起動しない: $TRIAGE_SETTINGS" >&2
  exit 1
fi

# rg を許可リストに足さない理由: --pre で任意のコマンドを実行できるため。読み取りだけの rg は足さなくても通る。
# ユーザーの設定を読ませない理由: 対話用の hook（iPhone への完了通知など）やプラグインまで毎回動くため。
status=0
reply="$(claude -p "$TRIAGE_PROMPT" \
  --model opus \
  --setting-sources project \
  --settings "$TRIAGE_SETTINGS" \
  --strict-mcp-config --mcp-config "$TRIAGE_MCP_CONFIG" \
  --permission-mode dontAsk --allowedTools Grep 'Bash(git log:*)' 'Bash(git show:*)' \
  --disallowedTools 'Bash(git *--output*)' 'Bash(git *--ext-diff*)' 'Bash(git *--textconv*)' 'Bash(git *--no-index*)' \
  --append-system-prompt "無人の定期実行です。通知を読めて、手順を最後まで終えたとき（対象が無かったときを含む）だけ、返答の最後の行に $completed_marker とだけ書いてください。認可切れなどで通知を読めなかったとき、途中で終えたときは書かず、理由を書いてください。" \
  </dev/null)" || status=$?
printf '%s\n' "$reply"
[ "$status" -eq 0 ] || exit "$status"

# 終了コードだけで判断しない理由: MCP の認可が切れていても、claude は「読めなかった」と答えて正常終了するため。
if [ "$(tail -n 1 <<<"$reply")" != "$completed_marker" ]; then
  echo "完了の印が無いため失敗として扱う" >&2
  exit 1
fi
