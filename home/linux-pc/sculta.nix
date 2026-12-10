{ pkgs, lib, config, ... }:
let
  sculta = pkgs.callPackage ../../pkgs/sculta.nix { };

  claude-mcp-add = pkgs.writeShellApplication {
    name = "claude-mcp-add";
    runtimeInputs = [ pkgs.claude-code pkgs.jq ];
    text = builtins.readFile ./claude-mcp-add.sh;
  };

  # ${sculta}/bin ではなく profileDirectory を使う理由: 登録は「未登録のときだけ」行うので、
  # store パスを書くと sculta を上げたときに古いパスのまま残り、GC 後に起動できなくなる。
  scultaMcp = "${config.home.profileDirectory}/bin/sculta-mcp";
in
{
  home.packages = [ sculta ];

  # settings.json の mcpServers は Claude Code が読まず、programs.claude-code.mcpServers は
  # claude-code.nix の settings.json 自前管理と二重になる。.claude.json は Claude Code も
  # 書き換えるので symlink にできず、claude mcp add で登録する。
  # linkGeneration の後にする理由: installClaudePlugins と同じく今回の世代の設定で claude を動かすため。
  home.activation.addScultaMcp = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    for claude_dir in "$HOME/.claude" "$HOME/.claude-private"; do
      run ${lib.getExe claude-mcp-add} "$claude_dir" sculta ${lib.escapeShellArg scultaMcp}
    done
  '';
}
