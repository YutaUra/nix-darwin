# linux-pc を承認つきで switch する仕組み

常駐の AI アシスタント（自分のユーザーで動く systemd のユーザー unit）から、
自分が承認したときだけ linux-pc に `nixos-rebuild switch` をかけるための仕組み。
定義は `hosts/linux-pc/nixos-switch.nix` と `hosts/linux-pc/nixos-switch.sh`。

## 使い方

```sh
systemctl start --no-block nixos-switch@<main のコミットの sha（40 桁）>.service
journalctl -u 'nixos-switch@*' -f   # 進み具合と結果
```

sudo は要らない。自分のユーザー（yutaura）なら誰が呼んでも start できる。
承認の確認は呼ぶ側（アシスタント）が持ち、この仕組みは「何を適用できるか」を絞る。

## 何をするか

`nixos-switch@<sha>.service` は root で動く oneshot の template unit。

1. インスタンス名が 40 桁の小文字の 16 進でなければ失敗する
2. ほかの `nixos-switch@` が走っていれば失敗する（`/var/lib/nixos-switch/lock` の flock）
3. `https://github.com/YutaUra/nix-darwin` の main を `/var/lib/nixos-switch/repo.git` に取ってくる
4. sha が main の先頭か祖先でなければ失敗する
5. そのコミットを `/var/lib/nixos-switch/checkout` に取り出し、
   `nixos-rebuild switch --flake /var/lib/nixos-switch/checkout#linux-pc` を実行する

`/var/lib/nixos-switch` は root だけが入れる（0700）。ログは journal に出る。

polkit の規則で、yutaura には `nixos-switch@<40 桁の 16 進>.service` の **start だけ**を許す。
stop・restart や、ほかの unit の操作は今までどおり認証が要る。

## なぜこの形か

- **sudoers に NOPASSWD を足さない**: sudo は SSH エージェント経由の Touch ID で確かめていて、
  常駐のプロセスからは通せない。かといって `nixos-rebuild` を NOPASSWD にすると、
  手元の flake は自分のユーザーで書き換えられるので、同じユーザーで動く AI のエージェントが
  flake を書き換えて switch するだけで root を取れてしまう
- **GitHub の main だけを適用する**: main に入るには自分のマージが要る。手元の作業ツリーを
  いくら書き換えても、root で適用されるのはマージ済みのコミットだけになる
- **sha で指定する**: 「main の最新」ではなく、承認したときに見たコミットそのものを適用するため。
  承認のあとに main が進んでも、承認していない変更は入らない
- **stop を許さない**: 走っている switch を途中で止められると、設定が中途半端に切り替わったまま残るため
- **`restartIfChanged = false`**: switch の中でこの unit 自身の定義が変わっても、
  走っている switch を止めないため（`system.autoUpgrade` と同じ）

## 最初の 1 回

この unit と polkit の規則は、まだ入っていない linux-pc には無い。
この変更が main に入ったら、最初の 1 回だけは手で switch して入れる。

```sh
sudo nixos-rebuild switch --flake '.#linux-pc'
```

それ以降は、アシスタントから `nixos-switch@<sha>.service` で switch できる。

## テスト

```sh
bash hosts/linux-pc/test-nixos-switch.sh hosts/linux-pc/nixos-switch.sh
```

GitHub は手元の git リポジトリ、`nixos-rebuild` は偽物に差し替えて、
sha の検証・main の祖先かどうかの確認・同時実行の禁止を確かめる。
