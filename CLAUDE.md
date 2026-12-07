# nix-darwin configuration

macOS の設定を Nix で宣言的に管理するリポジトリ。nix-darwin + home-manager + nix-homebrew を使用。
Linux 開発コンテナ向けには home-manager 単体での設定を、個人の Linux マシン（linux-pc）向けには NixOS の設定も提供。

## ディレクトリ構造（3層）

```
common/          … 全プロファイル共通のシステム設定（macOS）
profiles/        … プロファイル固有のシステム設定（private, recruit）
hosts/           … マシン固有の設定（hostPlatform, import の組み立て）
home/common/     … 全プロファイル共通の home-manager 設定
home/{profile}/  … プロファイル固有の home-manager 設定（private, recruit, qall-k8s, linux-pc）
overlays/        … nixpkgs パッケージの一時的な override（nixpkgs が追いついたら削除）
```

- `common/` はシステム設定（macOS defaults, fonts, sudo, homebrew, auto-update）
- `profiles/` は `allowUnfreePredicate` 等のプロファイル差分
- `hosts/` は `common` + `profiles/*` + ホスト固有 `homebrew.nix` を import する
- `home/common/` はパッケージ、shell, git, starship, ghostty, claude-code の設定
  - `shell-base.nix` は macOS/Linux 共通のシェル設定、`shell.nix` は macOS 固有（colima 自動起動）
- `home/{profile}/` はプロファイル固有パッケージや git 設定の拡張枠
  - `home/linux-pc/` と `home/qall-k8s/` は `home/common/default.nix` を import せず、必要なファイルを個別に import する。
    `home/common/` にファイルを足しても自動では入らない。overlay のパッケージを使うなら `flake.nix` の各構成の overlays にも足す
- `scripts/install` は K8s コンテナ用セットアップスクリプト（`/quipper/dotfiles/install` にコピーして使用）

## flake.nix の構造

`mkDarwin` ヘルパーが `hostname`, `username`, `profile` を受け取り darwinSystem を構築する。`configName` が specialArgs で各モジュールに渡される。

現在の darwinConfigurations（macOS 用）:
- `private` — 個人マシン（hosts/private）
- `recruit` — 仕事マシン（hosts/recruit）

現在の nixosConfigurations（NixOS 用、`mkDarwin` は使わない）:
- `linux-pc` — 個人の Linux マシン（hosts/linux-pc/configuration.nix、home/linux-pc）

現在の homeConfigurations（Linux 用）:
- `qall-k8s` — K8s 開発コンテナ（home/qall-k8s、aarch64-linux）

## ビルド・適用コマンド

### macOS（darwin-rebuild）

```sh
sudo darwin-rebuild switch --flake '.#private'
sudo darwin-rebuild switch --flake '.#recruit'
darwin-rebuild build --flake '.#private'   # build のみ（sudo 不要）
```

`switch` には sudo が必要。`build` のみであれば不要。

ただし `build` は CPU コストが高い。変更の検証目的では下記「変更後の検証方針」を参照。

### linux-pc（NixOS）

```sh
sudo nixos-rebuild switch --flake '.#linux-pc'
```

sudo は SSH エージェント経由の Touch ID で承認する。`sudo -n` だと承認を出す前に失敗するので付けない。

### Linux コンテナ（home-manager）

K8s 開発コンテナでは `/quipper/dotfiles/install` が自動実行され、Nix + home-manager がセットアップされる。

手動で適用する場合：
```sh
cd ~/.config/home-manager
git pull
home-manager switch --flake .#qall-k8s
```

## 変更後の検証方針

**Claude は原則としてビルド（`darwin-rebuild build` / `nix build`）を実行しない。**

このリポジトリは Rust 製ツール（gws, herdr）を
ソースからビルドするため、build はキャッシュミス時に CPU を数分〜数十分占有し、
作業中のマシンの体感速度を大きく損なう。

代わりにコストの低い順で検証する。

| レベル | コマンド | 検出できるもの | コスト |
|---|---|---|---|
| L0 構文 | `nix-instantiate --parse <変更した>.nix` | 構文エラー | 一瞬 |
| L1 評価 | `taskpolicy -b nix eval --raw '.#darwinConfigurations.<profile>.config.system.build.toplevel.drvPath'` | option 名タイポ、型不一致、未定義 attribute、import 漏れ、`git add` 忘れ | コンパイルなし（1 回あたり CPU 数秒〜数十秒・メモリ約 2GB） |
| L2 ビルド | `darwin-rebuild build --flake '.#<profile>'` | 実際のビルド失敗のみ | 高 CPU |

- 既定は **L0 → L1 まで**。Nix は評価と実現が分離しており、設定の誤りは L1 で落ちる
- **L2 はユーザーが明示的に「ビルドして」と言った場合のみ**実行する。自発的に走らせない
- home-manager 側は `taskpolicy -b nix eval --raw '.#homeConfigurations.qall-k8s.activationPackage.drvPath'`
- linux-pc の設定は `nice -n 19 nix eval --raw '.#nixosConfigurations.linux-pc.config.system.build.toplevel.drvPath'`
- macOS では L1 は必ず `taskpolicy -b` を付けて実行する。macOS の background QoS で高効率コアに寄せ、
  I/O 優先度も下げるため、作業中のマシンがカクつかない。
  `taskpolicy` は macOS にしか無いので、Linux では `nice -n 19` を使う
- L1 は**変更の影響を受けるプロファイルだけ**評価する。全プロファイルの一括評価はしない
  - `common/`・`home/common/` → private と recruit（qall-k8s と linux-pc は、それぞれの `home/<name>/default.nix` が import しているファイルを変えたときだけ）
  - `profiles/<name>/`・`hosts/<name>/`・`home/<name>/` → そのプロファイルだけ（`home/private/` のうち linux-pc も import しているファイルは linux-pc も）
  - `flake.nix`・`flake.lock`・`overlays/` → 影響する全プロファイル
- 新規パッケージ追加・overlay の rev 変更など評価では検出できない変更をした場合は、
  「L1 は通ったが実ビルドは未検証」と明示して報告し、ビルドするかの判断をユーザーに委ねる
- L2 を回すときは `--max-jobs 2 --cores 4` 等で CPU を絞る
- ユーザーレベルの TDD ガイドライン「変更後は必ず全テストを実行する」は、
  このリポジトリでは「L1 評価を通す」と読み替える

## 自動更新（現在無効）

`common/auto-update.nix` で LaunchAgent を定義。有効化するには `common/default.nix` で import をコメント解除する。

## 設定を追加する際の方針

- 両プロファイル共通 → `common/` または `home/common/`
- プロファイル固有 → `profiles/{name}/` または `home/{name}/`
- マシン固有（homebrew casks 等）→ `hosts/{name}/`
- Nix module system によりリスト型（`home.packages`, `homebrew.casks` 等）は複数モジュールから定義するとマージされる

## Git ワークフロー

- PR は不要。main ブランチに直接 commit & push する
- コミットメッセージは日本語で書く

## 注意

- 新規 .nix ファイル作成後は `git add` が必要（flake は Git 追跡ファイルのみ評価）
- このリポジトリは **public**。仕事や個人のプロジェクトの名前（リポジトリ名・組織名・サービス名）は、コード・コメント・コミットメッセージ・PR に書かない。「compose を使うリポジトリ」「devShell が node だけを持つリポジトリ」のように、性質で一般化して書く。PR の本文の編集履歴や force push 前のコミットは GitHub に残り、後から消せないため
