# terra（agent orchestration 基盤）の常駐プロセスを動かす。Slack から作者のメンションを受けて Claude Code のセッションを動かす。
# ログアウト中も Slack からの指示を受けられるよう、ホスト側の linger（hosts/linux-pc/configuration.nix）に頼る。
{ config, pkgs, ... }:
let
  terraDir = "${config.home.homeDirectory}/work/github.com/yutaura-dev/terra";
  # CLI は direnv exec を通さない: 常駐プロセスに頼むだけで token は要らず、.env.local の token を CLI の環境に読み込まないため。
  # bun は既定で実行した場所の .env・bunfig.toml（preload でコードを動かせる）を読むので、.env は読まず、bunfig.toml は terra のものに固定する
  terraCli = pkgs.writeShellScriptBin "terra" ''
    exec ${pkgs.bun}/bin/bun --no-env-file --config=${terraDir}/bunfig.toml \
      ${terraDir}/src/cli/main.ts "$@"
  '';
in
{
  home.packages = [ terraCli ];

  systemd.user.services.terra = {
    Unit.Description = "terra daemon (agent orchestration)";
    Service = {
      WorkingDirectory = terraDir;
      # Nix のパッケージにせず direnv exec でリポジトリから動かす理由: terra の devShell の bun と、
      # .env / .env.local の環境変数（Slack の manager の token）を開発時と同じ形で読み、token を Nix store に入れないため
      ExecStart = "${config.home.profileDirectory}/bin/direnv exec . bun run src/daemon/main.ts";
      Restart = "on-failure";
      RestartSec = 5;
      # direnv の use flake が nix を、agent のセッションが git などを使うため
      Environment = [ "PATH=${config.home.profileDirectory}/bin:/run/current-system/sw/bin" ];
    };
    Install.WantedBy = [ "default.target" ];
  };
}
