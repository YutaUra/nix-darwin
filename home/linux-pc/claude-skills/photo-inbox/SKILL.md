---
name: photo-inbox
description: ユーザーが iPhone などから送ってきた写真を、linux-pc の ~/inbox から探して読む。Use when「送った写真を見て」「inbox の写真」「さっき上げた画像」「スクショ送ったので見て」のように、手元の端末から送った画像を見るよう頼まれたとき。Moshi やチャットに直接貼られた画像、Google ドライブなど別の場所にある画像には使わない。
---

# 送られてきた写真を読む

iPhone の共有シート（ショートカット）や `https://upload.tailac853a.ts.net` から送った写真は、
linux-pc の inbox-upload サービスが `~/inbox/<YYYY-MM-DD>/<HHMMSS>-<元の名前>` に保存する。

- HEIC は受け取った時点で JPEG に変換済み。そのまま Read で読める
- 30 日たったものは自動で消える

## 探し方

「さっき送った」「最新の」なら、更新日時の新しい順に見る。

```sh
ls -t ~/inbox/*/* | head
```

ユーザーがパス（共有シートがクリップボードに入れたもの）を貼ってきたら、それをそのまま Read する。

複数枚あってどれか分からないときは、時刻と枚数を伝えて確かめる。

## 届いていないとき

`systemctl status inbox-upload` と `journalctl -u inbox-upload -n 50` を見る。
403 は Tailscale のログイン名が違う端末から送ったとき、421 は URL のホスト名が違うとき。
