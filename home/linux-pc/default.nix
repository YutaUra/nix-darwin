{ lib, pkgs, ... }: {
  imports = [
    ../common/git.nix
    ../common/shell-base.nix
    ../common/starship.nix
    ../common/claude-code.nix
    ../common/ghq.nix
    ../common/direnv.nix
    ../common/herdr.nix
  ];

  # この PC に home-manager を入れた時点の版。上げると既存ファイルの扱いが変わるので、入れた後は変えない。
  home.stateVersion = "26.05";

  # git.nix の core.editor（code --wait）を上書きする理由: linux-pc には VS Code が無く、
  # SSH の中で git commit のエディタが開けないため。
  programs.git.settings.core.editor = lib.mkForce "vim";
  # git の https 認証にも gh のトークンを使う（gitCredentialHelper は既定で有効）。
  # SSH 鍵（Mac の 1Password の転送）にしない理由: iPhone の Moshi から入ったときは
  # 転送するエージェントが無く、linux-pc 上の Claude Code が clone も push もできなくなるため。
  programs.gh = {
    enable = true;
    settings.git_protocol = "https";
    # SSH の中には開けるブラウザが無く、xdg-open が候補を順に試して失敗するため、URL を表示するだけにする。
    settings.browser = "echo";
  };

  home.packages = [
    pkgs.vim
    pkgs.claude-code
    pkgs.herdr
    # Mac は macOS 標準の python3 で足りているが、NixOS には入っていない。
    pkgs.python3
    # playwright-cli が CDP で attach する Agent 用ブラウザ。Playwright が自分で落とすブラウザは
    # NixOS では共有ライブラリが解決できず起動しないため、nixpkgs の chromium を使う。
    pkgs.chromium
    pkgs.fd
    pkgs.ripgrep
    # devShell が node だけを持ち、pnpm は packageManager の版を corepack で入れる前提のリポジトリがある。
    # devShell の外でも node と pnpm を使えるよう、Mac と同じ組み合わせにする。
    pkgs.nodejs_22
    # priority = 0: nodejs_22 も corepack を同梱しており、bin が衝突するため単体の corepack を優先する。
    # doInstallCheck = false: Mac と同じく upstream の Disable.test.ts が失敗するため。
    (pkgs.corepack.overrideAttrs (old: { doInstallCheck = false; meta = old.meta // { priority = 0; }; }))
  ];
}
