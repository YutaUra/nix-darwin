#!/usr/bin/env bash
# login-reminder.sh のテスト。使い方: bash test-login-reminder.sh <login-reminder.sh>
set -u
script="$1"
fail=0

reminds() {
  printf '{"tool_input":{"command":%s}}' "$(jaq -Rn --arg c "$1" '$c')" | bash "$script" | jaq -e '.hookSpecificOutput.additionalContext | test("login-relay")' > /dev/null
}

expect_remind() { reminds "$1" || { echo "FAIL: 知らせるべき: $1"; fail=1; }; }
expect_silent() { ! reminds "$1" || { echo "FAIL: 知らせないべき: $1"; fail=1; }; }

expect_remind "aws sso login --use-device-code --profile x"
expect_remind "AWS_PROFILE=x aws sso login"
expect_remind "gcloud auth login --no-launch-browser"
expect_remind "gcloud auth application-default login"
expect_remind "cd foo && gh auth login -h github.com"
expect_remind "az login --use-device-code"
expect_remind "npx wrangler login"
expect_remind "tmux new-session -d -s login 'firebase login --no-localhost'"

expect_silent "aws s3 ls"
expect_silent "gcloud auth list"
expect_silent "login-relay notify --cli 'aws sso login' --kind device --url https://x"
expect_silent "rg 'sso login' docs"
expect_silent "echo blogin"

[ "$fail" = 0 ] && echo ok
exit "$fail"
