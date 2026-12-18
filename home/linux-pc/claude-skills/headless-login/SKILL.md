---
name: headless-login
description: linux-pc（ブラウザのない環境）で、ブラウザでの承認が要る CLI のログイン（aws sso login / gcloud auth login / gh auth login / az login / wrangler login / firebase login など）を、Slack の #linux-pc-auth に知らせてユーザーに iPhone などで承認してもらい、返事（コードや URL）を Slack のスレッドか Claude Code のチャットで受け取って完了させる。Use when ログインやトークンの期限切れで CLI が認証を求めたとき、「ログインして」と頼まれたとき、login-reminder hook に促されたとき。API トークンを環境変数やファイルで渡すだけの認証には使わない。
---

# ブラウザのない linux-pc で CLI にログインする

ユーザーはたいてい端末の前にいない。承認用の URL はチャットに書くだけでなく、必ず `login-relay` で Slack に知らせる（通知が鳴る）。

## 1. どの型かを決めて実行する

| 型 | 例 | 実行の仕方 |
| --- | --- | --- |
| device（承認するだけ） | `aws sso login --use-device-code`、`gh auth login`（one-time code）、`az login --use-device-code` | 普通に実行し、出力を読みながら終わるのを待つ |
| code（承認後のコードを貼り戻す） | `gcloud auth login --no-launch-browser`、`firebase login --no-localhost` | 入力を送り込めるよう tmux の中で実行する |
| callback（localhost に戻ってくる） | `gcloud auth login`（既定）、`wrangler login` など code 型の選択肢が無いもの | 普通に実行する。戻り先のポートを出力の URL（`redirect_uri=http://localhost:PORT`）から読む |

選べるなら device → code → callback の順に選ぶ（ユーザーの手間が少ない順）。

ログインのコマンドは承認まで終わらないので、待つあいだも出力を読めるように実行する。
REPL なら短い timeout で background に回し、`running.outputPath` のファイルを読む。code 型は tmux を使う:

```sh
tmux new-session -d -s login -x 250 'gcloud auth login --no-launch-browser 2>&1 | tee ~/.cache/login.log'
sleep 3; cat ~/.cache/login.log
```

## 2. Slack に知らせる

```sh
ts=$(login-relay notify --cli 'gcloud auth login' --kind code --url '<出力の URL>')
# device: --code <出力に出たコード>   callback: --port <戻り先のポート>
```

device 型は `--code` を必ず付ける。AWS（`*.amazonaws.com` / `*.awsapps.com`）の URL なら、
login-relay が `user_code` を埋め込んだ URL にして送るので、ユーザーはコードを打たずに承認できる
（aws の出力に出る URL とコードをそのまま渡せばよい。すでに `user_code` 付きならそのまま）。

チャットにも同じ URL と、Slack に送ったことを書く。

## 3. 返事を待つ（device 型は不要。コマンドが終わるのを待つ）

```sh
login-relay wait "$ts" --kind code            # または --kind callback --port 8085
```

Slack のスレッドへの本人の返信を受け取ると、値を出力して終わる（10 分で時間切れ、終了コード 2）。
callback 型は `http://localhost:<port>/` か `127.0.0.1` の URL しか受け取らない。

ユーザーがチャットで答えてきたら、それを使う（wait は止めてよい）。callback 型の URL をチャットで受け取ったときも、
`login-relay` と同じく「http で、ホストが localhost か 127.0.0.1、ポートが待っているもの」以外は使わない。

## 4. 返事を CLI に渡す

- code 型: `tmux send-keys -t login -- '<コード>' Enter`
- callback 型: `curl -sS '<URL>'`（linux-pc 上で待っている CLI に code が届き、ログインが終わる）

## 5. 結果を知らせる

```sh
login-relay done "$ts"                       # 成功
login-relay done "$ts" --error '<理由>'       # 失敗
```

終わったら tmux のセッションを閉じ、ログを消す（`tmux kill-session -t login; rm -f ~/.cache/login.log`）。

## 注意

- 承認するのはユーザー。URL を自分で開いたり、承認を代わりに進めたりしない
- 通知のスレッドに、トークンやパスワードなど秘密を書かない
- `login-relay` が失敗したら（トークンが無い・bot がチャンネルにいない）、チャットだけで進め、そのことを伝える
