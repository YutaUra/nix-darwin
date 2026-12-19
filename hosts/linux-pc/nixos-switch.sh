#!/usr/bin/env bash
# 使い方: nixos-switch <コミットの sha>
# 手元の作業ツリーを使わない理由: 普段のユーザーで書き換えられるため、それを root で適用すると、
# 同じユーザーで動く AI のエージェントが flake を書き換えるだけで root を取れてしまう。
# main に入るには自分のマージが要る。
set -euo pipefail

sha="${1:-}"
if ! [[ "$sha" =~ ^[0-9a-f]{40}$ ]]; then
  echo "sha は 40 桁の小文字の 16 進で指定する: $sha" >&2
  exit 2
fi

# インスタンス名ごとに別の unit になるため、systemd だけでは別の sha の switch が並んで走ってしまう。
exec 9>"$STATE_DIRECTORY/lock"
if ! flock --nonblock 9; then
  echo "ほかの switch が走っているため中止する" >&2
  exit 1
fi

repo="$STATE_DIRECTORY/repo.git"
checkout="$STATE_DIRECTORY/checkout"

if [ ! -d "$repo" ]; then
  git init --quiet --bare "$repo"
fi
# remote を設定に残さない理由: 取りにいく先を unit の環境変数だけで決め、repo.git の中身に左右されないため。
git -C "$repo" fetch --quiet --no-tags "$NIXOS_SWITCH_REPO" "+refs/heads/$NIXOS_SWITCH_BRANCH:refs/heads/$NIXOS_SWITCH_BRANCH"

if ! git -C "$repo" merge-base --is-ancestor "$sha" "refs/heads/$NIXOS_SWITCH_BRANCH" 2>/dev/null; then
  echo "$NIXOS_SWITCH_BRANCH に入っていないコミットは適用しない: $sha" >&2
  exit 1
fi

# git worktree にしない理由: .git の無いただのディレクトリにして、nix が path の flake として
# 中身だけを読むようにするため（手元の git の状態に左右されない）。
rm -rf "$checkout"
mkdir "$checkout"
git -C "$repo" archive "$sha" | tar -x -C "$checkout"

echo "$sha を適用する"
nixos-rebuild switch --flake "$checkout#$NIXOS_SWITCH_HOST"
