#!/usr/bin/env bash
# nixos-switch の振る舞いテスト
# 使い方: test-nixos-switch.sh <対象スクリプト>
# GitHub は手元の git リポジトリ、nixos-rebuild は引数と取り出した中身を記録する偽物に差し替えて動かす。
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
export REBUILD_ARGS="$WORK/rebuild-args" REBUILD_SAW="$WORK/rebuild-saw"
mkdir -p "$HOME" "$WORK/bin"
cat >"$WORK/bin/nixos-rebuild" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$REBUILD_ARGS"
flake="${3%#*}"
cat "$flake/version" >"$REBUILD_SAW"
EOF
chmod +x "$WORK/bin/nixos-rebuild"
export PATH="$WORK/bin:$PATH"

REMOTE="$WORK/remote"
git init -q -b main "$REMOTE"
commit_remote() { # commit_remote <中身>
  echo "$1" >"$REMOTE/version"
  git -C "$REMOTE" add -A; git -C "$REMOTE" commit -qm "$1"
  git -C "$REMOTE" rev-parse HEAD
}
V1="$(commit_remote v1)"
V2="$(commit_remote v2)"
git -C "$REMOTE" switch -q -c topic
TOPIC="$(commit_remote topic)"
git -C "$REMOTE" switch -q main

export NIXOS_SWITCH_REPO="$REMOTE" NIXOS_SWITCH_BRANCH=main NIXOS_SWITCH_HOST=linux-pc
export STATE_DIRECTORY="$WORK/state"
mkdir -p "$STATE_DIRECTORY"

reset_rebuild() { rm -f "$REBUILD_ARGS" "$REBUILD_SAW"; }
run() { "$SCRIPT" "$1" >"$WORK/out" 2>&1; }

reset_rebuild
assert "main の先頭のコミットを適用できる" run "$V2"
assert "取り出したコミットの中身で switch する" grep -qx v2 "$REBUILD_SAW"
assert "switch を指示する" grep -qx switch "$REBUILD_ARGS"
assert "取り出した場所の linux-pc を指す" grep -qx -- "--flake" "$REBUILD_ARGS"
assert "flake の出力名は linux-pc" grep -q '#linux-pc$' "$REBUILD_ARGS"

reset_rebuild
assert "main の祖先のコミットを適用できる" run "$V1"
assert "祖先のコミットの中身で switch する" grep -qx v1 "$REBUILD_SAW"

reset_rebuild
refute "main に入っていないコミットは適用しない" run "$TOPIC"
refute "main に入っていないコミットでは switch しない" test -e "$REBUILD_ARGS"

reset_rebuild
refute "40 桁でない sha は受け付けない" run "${V2:0:12}"
refute "40 桁でない sha では switch しない" test -e "$REBUILD_ARGS"

reset_rebuild
refute "大文字を含む sha は受け付けない" run "$(echo "$V2" | tr a-f A-F)"

reset_rebuild
refute "16 進でない文字を含む sha は受け付けない" run "--upload-pack=touch$(printf 'x%.0s' $(seq 1 22))"
refute "16 進でない sha では switch しない" test -e "$REBUILD_ARGS"

reset_rebuild
refute "存在しない sha は適用しない" run "$(printf '0%.0s' $(seq 1 40))"

reset_rebuild; mkdir -p "$STATE_DIRECTORY/checkout"; echo x >"$STATE_DIRECTORY/checkout/leftover"
run "$V2"
refute "前の回が取り出したファイルは残さない" test -e "$STATE_DIRECTORY/checkout/leftover"

reset_rebuild
exec 9>"$STATE_DIRECTORY/lock"; flock 9
refute "ほかの switch が走っている間は失敗する" run "$V2"
refute "ほかの switch が走っている間は switch しない" test -e "$REBUILD_ARGS"
exec 9>&-

reset_rebuild; V3="$(commit_remote v3)"
assert "前の回より後に main へ入ったコミットも取りにいく" run "$V3"
assert "新しいコミットの中身で switch する" grep -qx v3 "$REBUILD_SAW"

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
