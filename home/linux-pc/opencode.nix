# opencode を、ホスト側の litellm（hosts/linux-pc/litellm.nix）経由で使う。
{ pkgs, lib, config, ... }:
let
  litellmDir = "${config.xdg.configHome}/litellm";
  masterKeyFile = "${litellmDir}/master-key";
in
{
  programs.opencode = {
    enable = true;
    settings = {
      # opencode 自身の更新は store に書けず失敗する。版は flake.lock で上げる。
      update = "disable";
      model = "litellm/muse-ember-1.1";
      providers.litellm = {
        settings = {
          baseURL = "http://127.0.0.1:9342/v1";
          # 環境変数で渡さない理由: opencode は裏で常駐するサーバーが API を呼ぶため、最初に起動したシェルの環境に左右される。
          apiKey = "{file:${masterKeyFile}}";
        };
        # litellm からの自動検出に任せない理由: 2.5.1 では、設定ファイルに鍵を書いただけだと検出が動かず、モデルが出てこないため。
        models."muse-ember-1.1" = {
          name = "Muse Ember 1.1";
          # Chat Completions にしない理由: Meta の API では、推論の内容を次のターンに引き継げないため。
          package = "@opencode/ai/providers/openai-compatible/responses";
          capabilities = {
            tools = true;
            input = [ "text" "image" "pdf" ];
            output = [ "text" ];
            reasoning = {
              supported = true;
              effort = [ "minimal" "low" "medium" "high" "xhigh" "max" ];
            };
          };
          limit = {
            context = 1048576;
            output = 524288;
          };
        };
      };
    };
  };

  # プロジェクトの .mcp.json（mcpServers 形式）を OpenCode でも読むプラグイン。
  # 上流が標準で読むようになるまでの代替で、定義の正本は各プロジェクトの .mcp.json のままにする（ログインはクライアント別に要る）。
  xdg.configFile."opencode/plugins/mcp-json/index.ts".source =
    ./opencode-plugins/mcp-json/index.ts;

  # litellm の env ファイルを直接読ませない理由: {file:} はファイル全体を値にするうえ、Meta の API キーまで opencode に渡るため。
  home.activation.writeLitellmMasterKey = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    if [ -r ${litellmDir}/env ]; then
      run ${pkgs.writeShellScript "write-litellm-master-key" ''
        set -eu
        umask 077
        ${pkgs.gnused}/bin/sed -n 's/^LITELLM_MASTER_KEY=//p' "$1" > "$2"
      ''} ${litellmDir}/env ${masterKeyFile}
    fi
  '';
}
