# OpenPaper のサーバーを常駐させ、Claude Code から MCP で使えるようにする。
# エディタは tailscale serve で https://openpaper.<tailnet>.ts.net/ に出す（hosts/linux-pc/configuration.nix）。
# OpenPaper に認証は無いが、tailnet にいるのは自分の端末だけなので、ほかの Service と同じく tailnet 内に限って出す。
{ pkgs, lib, config, ... }:
let
  openpaper = pkgs.callPackage ../../pkgs/openpaper { };
  claude-mcp-add = pkgs.callPackage ./claude-mcp-add.nix { };
  # store パスではなく profileDirectory を使う理由は sculta.nix と同じ（登録は未登録のときだけ行うため）。
  openpaperBin = "${config.home.profileDirectory}/bin/openpaper";
in
{
  home.packages = [ openpaper ];

  systemd.user.services.openpaper = {
    Unit.Description = "OpenPaper design canvas and MCP server";
    Service = {
      ExecStart = "${openpaperBin} serve --no-open";
      Restart = "always";
      RestartSec = 10;
      Environment = [
        # 書き出しの PNG / PDF を描く headless ブラウザ。Playwright が落とすブラウザは NixOS では起動しない。
        "OPENPAPER_BROWSER=${lib.getExe pkgs.chromium}"
        # エディタのチャットから claude などのエージェント CLI を起動するため、profile の bin を PATH に通す。
        "PATH=${config.home.profileDirectory}/bin:/run/current-system/sw/bin"
      ];
    };
    Install.WantedBy = [ "default.target" ];
  };

  # HTTP の /mcp ではなく stdio の relay（openpaper mcp）で登録する理由: サーバーが落ちていても
  # relay が起動し直すため、service の再起動中に Claude Code を立ち上げても MCP がつながる。
  home.activation.addOpenpaperMcp = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    for claude_dir in "$HOME/.claude" "$HOME/.claude-private"; do
      run ${lib.getExe claude-mcp-add} "$claude_dir" openpaper ${lib.escapeShellArg openpaperBin} mcp
    done
  '';
}
