#!/usr/bin/env bash
# claude-failure-triage の振る舞いテスト
# 使い方: test-claude-failure-triage.sh <対象スクリプト>
# リモートは手元の git リポジトリ、claude は引数を記録する偽物に差し替えて動かす。
set -u
SCRIPT="$(realpath "$1")"
PASS=0; FAIL=0
ok() { PASS=$((PASS+1)); echo "ok: $1"; }
ng() { FAIL=$((FAIL+1)); echo "NG: $1"; }
assert() { # assert <説明> <コマンド...>
  local name="$1"; shift
  if "$@"; then ok "$name"; else ng "$name"; fi
}
refute() { # refute <説明> <コマンド...>
  local name="$1"; shift
  if "$@"; then ng "$name"; else ok "$name"; fi
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export HOME="$WORK/home" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export CLAUDE_ARGS="$WORK/claude-args" CLAUDE_REPLY="$WORK/claude-reply" CLAUDE_EXIT="$WORK/claude-exit"
mkdir -p "$HOME" "$WORK/bin"
cat >"$WORK/bin/claude" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$CLAUDE_ARGS"
cat "$CLAUDE_REPLY"
exit "$(cat "$CLAUDE_EXIT")"
EOF
chmod +x "$WORK/bin/claude"
export PATH="$WORK/bin:$PATH"

REMOTE="$WORK/remote"
git init -q -b main "$REMOTE"
commit_remote() { # commit_remote <手順書の中身>
  echo "$1" >"$REMOTE/procedure.md"; echo '{}' >"$REMOTE/guard.json"; echo '{}' >"$REMOTE/mcp.json"
  git -C "$REMOTE" add -A; git -C "$REMOTE" commit -qm "$1"
}
commit_remote v1
export TRIAGE_CHECKOUT="$WORK/checkout" TRIAGE_REF=origin/main TRIAGE_PROMPT=/triage
export TRIAGE_SETTINGS=guard.json TRIAGE_MCP_CONFIG=mcp.json
git clone -q "$REMOTE" "$TRIAGE_CHECKOUT"

reset_claude() { rm -f "$CLAUDE_ARGS"; printf '通知なし\nTRIAGE_COMPLETED\n' >"$CLAUDE_REPLY"; echo 0 >"$CLAUDE_EXIT"; }
run() { "$SCRIPT" >"$WORK/out" 2>&1; }

reset_claude; commit_remote v2
assert "完了の印があれば成功する" run
assert "起動の前に手順書を最新にする" grep -qx v2 "$TRIAGE_CHECKOUT/procedure.md"
assert "設定したプロンプトを渡す" grep -qx -- /triage "$CLAUDE_ARGS"
assert "操作を制限する設定を渡す" grep -qx -- guard.json "$CLAUDE_ARGS"
assert "許可していない操作は確認せずに拒否させる" grep -qx -- dontAsk "$CLAUDE_ARGS"
refute "任意のコマンドを実行できる rg は許可しない" grep -q "Bash(rg" "$CLAUDE_ARGS"
assert "git にファイルを書かせる指定は拒否する" grep -qF -- "Bash(git *--output*)" "$CLAUDE_ARGS"
assert "claude の返答をログに出す" grep -qx 通知なし "$WORK/out"

reset_claude; echo changed >"$TRIAGE_CHECKOUT/procedure.md"
run
assert "checkout の手元の変更は捨てる" grep -qx v2 "$TRIAGE_CHECKOUT/procedure.md"

reset_claude; echo x >"$TRIAGE_CHECKOUT/leftover"
run
refute "前の回が残したファイルは消す" test -e "$TRIAGE_CHECKOUT/leftover"

reset_claude; echo 'Slack を読めませんでした' >"$CLAUDE_REPLY"
refute "正常終了でも完了の印が無ければ失敗する" run
assert "失敗したときも返答をログに出す" grep -q 読めませんでした "$WORK/out"

reset_claude; echo 1 >"$CLAUDE_EXIT"
refute "claude が異常終了したら失敗する" run

reset_claude; git -C "$REMOTE" rm -q guard.json; git -C "$REMOTE" commit -qm "remove guard"
refute "操作を制限する設定が無ければ失敗する" run
refute "操作を制限する設定が無ければ claude を起動しない" test -e "$CLAUDE_ARGS"

reset_claude; mv "$REMOTE" "$REMOTE.gone"
refute "手順書を更新できなければ失敗する" run
refute "手順書を更新できなければ claude を起動しない" test -e "$CLAUDE_ARGS"

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
