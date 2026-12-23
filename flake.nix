{
  description = "nix-darwin configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nix-darwin.url = "github:nix-darwin/nix-darwin";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";
    home-manager.url = "github:nix-community/home-manager";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";
    # HEAD 追従にしない理由: c11cccf 以降の modules/brew.tail.sh は brew 7.x から
    # 再生成されており HOMEBREW_ORIGINAL_BREW_FILE の export を欠くため、
    # brew bundle が `key not found` で落ちる。上流が tail を直したら追従に戻す。
    nix-homebrew.url = "github:zhaofengli/nix-homebrew/09a921d0181146cf6163ec2cc1db7b6fd539a885";
    # herdr は nixpkgs を nixos-unstable にピンしているが follows 未宣言のため、
    # こちらから追従させて nixpkgs の二重取り込みを防ぐ（単体バイナリなので安全）。
    herdr.url = "github:ogulcancelik/herdr";
    herdr.inputs.nixpkgs.follows = "nixpkgs";
    # beads（bd）— gastown がエージェントの外部メモリとして使う issue tracker。
    # gastown を pkgs/gastown.nix で自前ビルドしているのにこちらは上流の overlay を
    # 使う理由: beads は上流が nix を現役で保守しており（overlay.nix / packages.nix
    # を公開し、vendorHash も HEAD と整合している）、completion 生成と
    # metrics 無効化を含む wrapper をそのまま享受できる。
    # packages ではなく overlay を使うのは、beads-unwrapped を
    # overlays/beads.nix で差し替えられるようにするため。
    #
    # nixpkgs を follows させる理由: 上流は nixos-25.11 をピンしていて Go 1.26.4 しか
    # 渡せず、HEAD の go.mod が要求する `go 1.26.5` を満たさないままビルドが落ちる。
    # こちらの nixpkgs（Go 1.26.8）へ寄せると解消し、nixpkgs の二重取り込みも防げる。
    beads.url = "github:gastownhall/beads";
    beads.inputs.nixpkgs.follows = "nixpkgs";
    # github-runner だけ旧 rev に固定する理由: b758f16 以降は依存の swift-collections 1.7.6 が
    # darwin で headerpad 不足により落ち、Hydra にもキャッシュが無い。nixpkgs 側が直ったら削除する。
    nixpkgs-github-runner.url = "github:NixOS/nixpkgs/1c872b8c508bbbfebc1b0b74777ff391ce0a574c";
    # 自宅 Linux PC 用。Mac の nixpkgs（unstable）と分ける理由: 24 時間動かす機械なので、
    # 毎週の flake.lock 更新でシステムごと unstable に追従させず、安定版の更新だけを受ける。
    nixpkgs-nixos.url = "github:NixOS/nixpkgs/nixos-26.05";
    # Mac 用の home-manager（master）ではなく、linux-pc の nixpkgs（nixos-26.05）に合わせた
    # リリースブランチを使う。master と安定版 nixpkgs の組み合わせは、オプションの差で壊れることがあるため。
    home-manager-nixos.url = "github:nix-community/home-manager/release-26.05";
    home-manager-nixos.inputs.nixpkgs.follows = "nixpkgs-nixos";
  };

  outputs = inputs@{ self, nixpkgs, nix-darwin, home-manager, nix-homebrew, ... }:
    let
      # herdr が静的リンクする Zig 製 libghostty-vt の compiler_rt.o には ld.bfd が
      # 解決できないリロケーションが .debug_loc と .eh_frame に残っており、GCC 16 を
      # 既定にした nixpkgs では "undefined reference to `no symbol'" でリンクが落ちる。
      # --strip-debug では失敗箇所が .debug_loc から .eh_frame へ移るだけで通らない。
      #
      # CARGO_TARGET_<TRIPLE>_LINKER ではなく RUSTFLAGS を使う理由: nixpkgs の
      # cargoBuildHook が前者を cargo の起動コマンドに直接渡すため上書きできない。
      # -Cforce-frame-pointers=yes を再掲する理由: 環境変数の RUSTFLAGS は cargo 設定側の
      # target.<triple>.rustflags を置き換え、nixpkgs の既定フラグが失われるため。
      herdrLinkedWithLld = pkgs:
        inputs.herdr.packages.aarch64-linux.default.overrideAttrs (old: {
          env = old.env // {
            RUSTFLAGS = "-Cforce-frame-pointers=yes -Clink-arg=-fuse-ld=lld -Clink-arg=-B${pkgs.lld}/bin";
          };
        });

      # macOS self-hosted GitHub Actions runner 用のサービスユーザー _ghrunner を
      # 宣言的に作成し、その home 環境を home-manager で管理する再利用モジュール。
      # 複数マシンで同じ runner ユーザーを用意できるよう、mkDarwin の extraModules に
      # 渡して opt-in する（recruit のような runner 不要なホストには入れない）。
      ghrunner = {
        # nix-darwin にこのユーザーの作成・管理を許可する（未列挙のユーザーは触らない安全弁）。
        users.knownUsers = [ "_ghrunner" ];
        users.users._ghrunner = {
          # uid 502 は macOS の通常ユーザー(501=管理者)の次に割り当てられる番号。
          # 既存マシンで手動作成済みの _ghrunner と一致させ、activation での uid 変更衝突を避ける。
          uid = 502;
          gid = 20; # staff（通常ユーザーと同じプライマリグループ）
          home = "/Users/_ghrunner";
          createHome = true; # 新規マシンではホームを自動作成する
          isHidden = true; # サービスアカウントなのでログイン画面には出さない
          shell = "/bin/zsh";
          description = "GitHub Runner";
        };
        home-manager.users._ghrunner = {
          imports = [ ./home/_ghrunner/default.nix ];
          home.username = "_ghrunner";
          home.homeDirectory = "/Users/_ghrunner";
        };
      };

      # flake input のソース（nixpkgs 等）を GC から守るためのモジュール。
      # 評価にしか使わないソースはシステムの closure に入らないため、Determinate Nix の
      # 自動 GC に消され、次の評価で数万ファイルの再ダウンロード・展開・ハッシュ計算が走る。
      #
      # system.extraDependencies を使わない理由: NixOS にしか無く nix-darwin には存在しない。
      # 代わりに /etc のファイルへストアパスを埋め込み、文字列 context 経由で実行時依存にする。
      # 推移的な input まで辿る理由: herdr の rust-overlay のような子 input も評価に使われ、
      # 直下の input だけでは同じ再取得が起きるため。
      retainFlakeInputs = { lib, ... }:
        let
          collect = ins:
            lib.concatMap
              (input: [ input.outPath ] ++ lib.optionals (input ? inputs) (collect (removeAttrs input.inputs [ "self" ])))
              (builtins.attrValues ins);
        in
        {
          environment.etc."flake-inputs".text =
            lib.concatStringsSep "\n" (lib.unique (collect (removeAttrs inputs [ "self" ]))) + "\n";
        };

      mkDarwin = { hostname, username, profile, extraModules ? [ ], system ? "aarch64-darwin" }:
        let configName = profile; in
        nix-darwin.lib.darwinSystem {
          inherit system;
          specialArgs = { inherit username configName; };
          modules = [
            { nixpkgs.overlays = [ (import ./overlays/claude-code.nix) (import ./overlays/gws.nix) (import ./overlays/logq.nix) (_: _: { herdr = inputs.herdr.packages.${system}.default; github-runner = inputs.nixpkgs-github-runner.legacyPackages.${system}.github-runner; }) inputs.beads.overlays.default (import ./overlays/beads.nix) ]; }
            ./hosts/${hostname}/default.nix
            retainFlakeInputs
            nix-homebrew.darwinModules.nix-homebrew
            {
              nix-homebrew = {
                enable = true;
                user = username;
                autoMigrate = true;
              };
            }
            home-manager.darwinModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.backupFileExtension = "before-nix";
              home-manager.extraSpecialArgs = { inherit username; herdr-src = inputs.herdr; };
              home-manager.users.${username} = {
                imports = [
                  ./home/common/default.nix
                  ./home/${profile}/default.nix
                ];
                home.username = username;
                home.homeDirectory = "/Users/${username}";
              };
            }
          ] ++ extraModules;
        };
    in
    {
      darwinConfigurations."private" = mkDarwin {
        hostname = "private";
        username = "yutaura";
        profile = "private";
        # 個人マシンを self-hosted GitHub Actions runner としても使うため _ghrunner を同居させる。
        extraModules = [ ghrunner ];
      };

      darwinConfigurations."recruit" = mkDarwin {
        hostname = "recruit";
        username = "01051961";
        profile = "recruit";
      };

      nixosConfigurations."linux-pc" = inputs.nixpkgs-nixos.lib.nixosSystem {
        modules = [
          # nixos-26.05 の claude-code は古いので、Mac と同じく最新版に差し替える。
          { nixpkgs.overlays = [ (import ./overlays/claude-code.nix) (import ./overlays/gws.nix) (final: _: { herdr = inputs.herdr.packages.${final.stdenv.hostPlatform.system}.default; }) ]; }
          # antigravity-cli は nixos-26.05 に無いので、Mac と同じ unstable から持ってくる。
          # litellm も unstable にする理由: nixos-26.05 の 1.86 は Meta Model API（meta/）に対応していないため。
          # opencode も unstable にする理由: nixos-26.05 は V1 で、設定の書式が現行の V2 と違うため。
          # legacyPackages を使わない理由: unfree を許可していない評価なので、unfree の検査で評価が止まる。
          # t3code も unstable にする理由: nixos-26.05 は 0.0.24 で、現行の 0.1 系から大きく遅れているため。
          # llm-with-decisions も unstable で作る理由: llm 0.36 が要求する openai>3 と sqlite-utils>=4 が
          # nixos-26.05 には無く、依存の検査でビルドが落ちるため。
          {
            nixpkgs.overlays = [
              (final: _:
                let
                  unstable = import inputs.nixpkgs {
                    system = final.stdenv.hostPlatform.system;
                    config.allowUnfreePredicate = pkg: final.lib.getName pkg == "antigravity-cli";
                  };
                in
                {
                  antigravity-cli = unstable.antigravity-cli;
                  litellm = unstable.litellm;
                  opencode = unstable.opencode;
                  # 既定で Codex を同梱するが使っていないので外す。claude と opencode は home.packages から PATH で見える。
                  t3code = unstable.t3code.override { enableCodex = false; };
                  llm-with-decisions = unstable.callPackage ./pkgs/llm-with-decisions.nix { };
                })
            ];
          }
          ./hosts/linux-pc/configuration.nix
          inputs.home-manager-nixos.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "before-nix";
            home-manager.extraSpecialArgs = { herdr-src = inputs.herdr; };
            home-manager.users.yutaura = import ./home/linux-pc/default.nix;
          }
        ];
      };

      homeConfigurations."qall-k8s" = home-manager.lib.homeManagerConfiguration {
        pkgs = import nixpkgs {
          system = "aarch64-linux";
          overlays = [
            (import ./overlays/claude-code.nix)
            (import ./overlays/gws.nix)
            (final: _: {
              herdr = herdrLinkedWithLld final;
            })
          ];
        };
        extraSpecialArgs = { herdr-src = inputs.herdr; };
        modules = [
          ./home/qall-k8s/default.nix
          {
            home.username = "quipper";
            home.homeDirectory = "/home/quipper";
          }
        ];
      };
    };
}
