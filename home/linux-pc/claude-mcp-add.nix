# Claude Code に MCP サーバーを「未登録のときだけ」登録するコマンド。sculta.nix と openpaper.nix で使う。
{ writeShellApplication, claude-code, jq }:
writeShellApplication {
  name = "claude-mcp-add";
  runtimeInputs = [ claude-code jq ];
  text = builtins.readFile ./claude-mcp-add.sh;
}
