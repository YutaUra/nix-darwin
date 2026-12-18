#!/usr/bin/env bash
# Claude Code の PreToolUse（Bash）hook。ブラウザでの承認が要るログインを実行しようとしたら、
# headless-login skill の手順（login-relay で Slack に知らせる）を思い出させる。止めはしない。
set -u
command="$(jaq -r '.tool_input.command // ""')"

# login-relay 自身の呼び出しは、引数に元のコマンド名を含むので除く。
case "$command" in *login-relay*) exit 0 ;; esac

# 先頭か、区切り（空白・; & | ( ' "）の直後に来るものだけを数える。rg 'sso login' のような検索は数えない。
pattern="(^|[[:space:];&|(\"'])(aws[[:space:]]+sso[[:space:]]+login|gcloud[[:space:]]+auth[[:space:]]+(application-default[[:space:]]+)?login|gh[[:space:]]+auth[[:space:]]+(login|refresh)|az[[:space:]]+login|wrangler[[:space:]]+login|firebase[[:space:]]+login|vercel[[:space:]]+login|fly(ctl)?[[:space:]]+auth[[:space:]]+login|npm[[:space:]]+login)"
printf '%s' "$command" | grep -Eq "$pattern" || exit 0

jaq -n '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: "このコマンドはブラウザでの承認が要るログインです。headless-login skill の手順に従い、承認用の URL が出たら login-relay notify で Slack に知らせ、login-relay wait で返事を待ってください。"}}'
