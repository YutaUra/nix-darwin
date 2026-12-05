# User-level instructions

## 検索コマンド

Bash で検索するときは `grep` / `find` ではなく `rg` / `fd` を使う。

## sudo

sudo は `-n` を付けずに実行する。本人確認は Touch ID（Mac）や、SSH エージェント経由の Touch ID（linux-pc）で行うため、
`-n` を付けるとパスワードを求められたものとして、確認を出す前に失敗する。
確認が出たらユーザーが承認するので、そのまま待つ。
