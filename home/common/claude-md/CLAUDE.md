# User-level instructions

## 検索コマンド

Bash で検索するときは `grep` / `find` ではなく `rg` / `fd` を使う。

## sudo

sudo は `-n` を付けずに実行する。本人確認は Touch ID（Mac）や、SSH エージェント経由の Touch ID（linux-pc）で行うため、
`-n` を付けるとパスワードを求められたものとして、確認を出す前に失敗する。
確認が出たらユーザーが承認するので、そのまま待つ。

## aws sso login

linux-pc で `aws sso login` を実行するときは `--use-device-code` を付ける。
linux-pc には SSH で入っていてブラウザを開けないため、既定のブラウザ方式（PKCE）では
localhost へのコールバックを受け取れず、ログインが終わらない。
表示された URL とコードをユーザーに伝え、ユーザーが手元のブラウザで承認するのを待つ。
