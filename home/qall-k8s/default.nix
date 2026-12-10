{ pkgs, lib, config, ... }:
let
  # LD_PRELOAD の jemalloc がシステムの libstdc++ を必要とするため、
  # zsh 起動前に LD_PRELOAD を解除するラッパー
  # wrapProgram を使わない理由:
  # wrapProgram は Nix の bash を shebang に使うが、その bash 自体が
  # libstdc++.so.6 に依存するため、symlink 未作成の環境で起動できない。
  # /bin/sh ならシステムの sh を使うので依存がない。
  zshWrapped = pkgs.symlinkJoin {
    name = "zsh-wrapped";
    paths = [ pkgs.zsh ];
    postBuild = ''
      rm $out/bin/zsh
      echo '#!/bin/sh' > $out/bin/zsh
      echo 'unset LD_PRELOAD' >> $out/bin/zsh
      echo 'exec ${pkgs.zsh}/bin/zsh "$@"' >> $out/bin/zsh
      chmod +x $out/bin/zsh
    '';
  };
in
{
  imports = [
    ../common/shell-base.nix
    ../common/starship.nix
    ../common/git.nix
    ../common/claude-code.nix
    ../common/tmux.nix
    ../common/yazi.nix
    ../common/direnv.nix
    ../common/herdr.nix
    ../common/gws.nix
  ];

  # zsh パッケージをラッパー版に置き換え
  programs.zsh.package = zshWrapped;

  # herdr が開くシェルを zsh shim（unset LD_PRELOAD 付き、installZshShim で配置）にする。
  # ${pkgs.zsh}/bin/zsh を直接指定しない理由: LD_PRELOAD の jemalloc が
  # libstdc++.so.6 依存を解決できず起動に失敗するため、shim 経由が必要。
  _herdr.extraConfig = ''
    [terminal]
    default_shell = "/usr/local/bin/zsh"
  '';

  # monorepo での git status 高速化
  programs.git.settings = {
    core.untrackedcache = true;
    core.fsmonitor = true;
  };

  # sapuri-agent-plugins は社内リポジトリのため recruit / qall-k8s のみで有効化する
  _claude.extraPlugins = {
    "figma-implementation-core@sapuri-agent-plugins" = true;
    "m365@sapuri-agent-plugins" = true;
    "k12-manage-web-devs@sapuri-agent-plugins" = true;
    "recpedia@sapuri-agent-plugins" = true;
    "cisco-vpn@sapuri-agent-plugins" = true;
    "feature-flag-cleanup@sapuri-agent-plugins" = true;
  };

  _claude.extraPermissions = [
    "Read(//quipper/monorepo/**)"
    "Edit(//quipper/monorepo/**)"
    "Write(//quipper/monorepo/**)"
  ];

  nixpkgs.config.allowUnfreePredicate = pkg:
    builtins.elem (pkgs.lib.getName pkg) [
      "claude-code"
    ];

  home.stateVersion = "24.11";
  home.sessionVariables = {
    # コンテナ環境で未設定の場合があるため明示的に設定
    USER = "quipper";

    # LANG/LC_ALL を C.UTF-8 にしない場合、Node 系 TUI ライブラリ
    # (Ink / cli-boxes 等) の is-unicode-supported が false を返し、
    # claude code の罫線が ASCII にフォールバックして `_` 混じりに崩れる。
    # en_US.UTF-8 を選ばない理由: locale-gen が必要なイメージがあり、
    # C.UTF-8 は glibc/musl ともに生成不要で使える。
    LANG = "C.UTF-8";
    LC_ALL = "C.UTF-8";
  };

  programs.zsh.initContent = ''
    # PATH を「image > aqua > nix > 既存」の順に構成する。
    #
    # 既存値に依存しない形で書く理由:
    # kubectl exec 経由の zsh が何らかの経路で login shell 相当になると
    # /etc/zsh/zprofile 経由で /etc/profile が走り、PATH が
    # /usr/local/bin:/usr/bin:/bin:/usr/local/games:/usr/games に上書きされる。
    # この場合 $path には既に nix-profile も aqua も含まれないため、単なる
    # 先頭追加では補強にならない。必要なディレクトリを明示的に積み直す。
    typeset -U path
    path=(
      /usr/local/bin
      /usr/bin
      /home/quipper/.local/share/aquaproj-aqua/bin
      /home/quipper/.nix-profile/bin
      $path
    )
  '';

  # bash 起動時に自動で zsh に切り替え（kubectl exec -- bash 対応）
  programs.bash = {
    enable = true;
    initExtra = ''
      # インタラクティブシェルかつ zsh が利用可能な場合、zsh に切り替え
      if [[ $- == *i* ]] && command -v zsh &> /dev/null; then
        exec zsh
      fi
    '';
  };

  home.packages = with pkgs; [
    # CLI ツール
    fd
    ripgrep
    jaq
    duckdb
    gh

    # Kubernetes
    argocd

    # AI コーディングエージェント用のターミナルマルチプレクサ
    herdr

    # 開発ツール
    claude-code
    google-cloud-sdk

    # Docker（build 用）
    docker-client
    docker-buildx

    # ランタイム
    nodejs_22
    # doInstallCheck = false: nixpkgs upstream の Disable.test.ts が失敗するため一時的にテストをスキップ
    (corepack.overrideAttrs (old: { doInstallCheck = false; meta = old.meta // { priority = 0; }; }))
    ruby
    python3
  ];

  # ~/.claude-private を別アカウント用 Claude Code 設定ディレクトリとして使う。
  # rules / settings.json は home/common/claude-code.nix で両方に展開済み。
  programs.zsh.shellAliases.claude-private =
    "CLAUDE_CONFIG_DIR=~/.claude-private command claude";

  # install スクリプトを最新版に同期
  home.activation.deployInstallScript = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    mkdir -p /quipper/dotfiles
    install -m 755 ${../../scripts/install} /quipper/dotfiles/install
  '';

  # デフォルトシェルを Nix の zsh に設定
  home.activation.setDefaultShell = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    ZSH_PATH="${pkgs.zsh}/bin/zsh"
    if ! /usr/bin/grep -q "$ZSH_PATH" /etc/shells 2>/dev/null; then
      echo "$ZSH_PATH" | /usr/bin/sudo tee -a /etc/shells
    fi
  '';

  # /usr/local/bin/zsh に zshWrapped の shim を設置する。
  # kubectl exec -- zsh は PATH 解決で /usr/bin/zsh を拾うため、zshWrapped の
  # unset LD_PRELOAD が走らず、後続の Nix プロセス（starship 等）で
  # LD_PRELOAD=/usr/lib/libjemalloc.so.2 が生きたまま走り、jemalloc の
  # libstdc++.so.6 依存を Nix 動的リンカが解決できずに失敗する。
  # /usr/local/bin は PATH で /usr/bin より優先されるので、ここに shim を
  # 置けば zsh の経路だけ確実に zshWrapped を通せる。
  # PATH を並べ替える方式を採らない理由: overlay の path-env.yaml が
  # 「image > aqua > nix」を明示ポリシーとしているため、ruby や node など
  # image 側 CLI の解決順序を崩さないようにする。
  home.activation.installZshShim = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    /usr/bin/sudo /usr/bin/ln -sfn "${zshWrapped}/bin/zsh" /usr/local/bin/zsh
  '';

  # systemd がないため nix-gc.timer も services.home-manager.autoExpire も動かない。
  # 世代を切らない限り全依存が gcroot として残り、GC は何も回収できない。
  # 日数ではなく世代数で切る理由: switch 頻度に依存せず保持上限が固定できる。
  # home-manager expire-generations を使わない理由: pkgs.nix 同梱の nix-env なら
  # PATH に依存せず絶対パスで参照できる。
  home.activation.expireGenerations = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    # パスは home-manager のバージョンで揺れる。決め打つと、存在しない側を指したとき
    # nix-env が別 profile を新規作成し、エラーも出ないまま expire されなくなる。
    for hmProfile in \
      "''${XDG_STATE_HOME:-$HOME/.local/state}/nix/profiles/home-manager" \
      "/nix/var/nix/profiles/per-user/${config.home.username}/home-manager"; do
      if [ -e "$hmProfile" ]; then
        $DRY_RUN_CMD ${pkgs.nix}/bin/nix-env \
          --profile "$hmProfile" --delete-generations +10
      fi
    done
  '';
}
