{ pkgs, ... }:
let
  live-todo = pkgs.callPackage ../../pkgs/live-todo.nix { };
in
{
  imports = [
    ./shell.nix
    ./starship.nix
    ./git.nix
    ./ghostty.nix
    ./claude-code.nix
    ./direnv.nix
    ./lazygit.nix
    ./herdr.nix
    ./gws.nix
  ];

  home.stateVersion = "24.11";

  # home-manager のマニュアル（man home-configuration.nix）生成を無効化する。
  # 生成過程の options.json が builtins.derivation に文脈なしストアパスを埋め込み、
  # 新しい Nix が「将来動かなくなる可能性がある」と warning を出すため。
  # man でオプションを引く習慣がなく、失うものが無いので生成ごと止める。
  manual.manpages.enable = false;

  home.packages = with pkgs; [
    # CLI ツール
    fd
    ripgrep
    duckdb
    awscli2
    ssm-session-manager-plugin
    ffmpeg
    ncdu
    watch

    # 開発ツール
    claude-code
    google-cloud-sdk
    zed-editor
    live-todo

    # Docker 関連
    colima
    docker-client
    docker-buildx
    docker-compose
    lima

    # ランタイム
    nodejs_22
    # herdr の hunk プラグインが `bunx hunkdiff` で hunk バイナリを解決するため
    bun
    # doInstallCheck = false: nixpkgs upstream の Disable.test.ts が失敗するため一時的にテストをスキップ
    (corepack.overrideAttrs (old: { doInstallCheck = false; meta = old.meta // { priority = 0; }; }))

    # IaC
    opentofu

    # その他
    _1password-cli
  ];

  # gh は home.packages ではなく programs.gh で管理する理由:
  # extensions（gh-stack 等）を宣言的に管理できるのは programs.gh のみのため。
  programs.gh = {
    enable = true;
    extensions = with pkgs; [
      gh-stack
      gh-actions-lock
    ];
    # 既存の ~/.config/gh/config.yml にあった設定を宣言に取り込んだもの。
    # hosts.yml（認証情報）は home-manager 管理外なのでそのまま残る。
    settings = {
      git_protocol = "https";
      aliases = {
        co = "pr checkout";
      };
    };
  };

  programs.zsh.shellAliases = {
    terraform = "tofu";
  };
}
