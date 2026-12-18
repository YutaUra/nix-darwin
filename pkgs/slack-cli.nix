# Slack の公式 CLI（slackapi/slack-cli）。nixpkgs の slack-cli は同名の別ツールなので使えない。
# ソースから buildGoModule しない理由: 版を上げるたびに vendorHash と ldflags（版の埋め込み）も
# 追う必要があるが、公式配布のバイナリは静的リンクでそのまま動くため。
# 最新の版は https://docs.slack.dev/tools/metadata.json（公式インストーラーも参照している）で分かる。
{ stdenvNoCC, fetchurl }:

let
  version = "4.16.0";
  assets = {
    x86_64-linux = {
      name = "linux_amd64";
      hash = "sha256-sYFw7ht2s2UPJkB5CWWl1bjFM5oE3GEDx2ZjQdjcBQw=";
    };
    aarch64-darwin = {
      name = "macOS_arm64";
      hash = "sha256-gEKnen/npxYhpCaxERPB20fRRvkKYVJcZThheXv+l2Y=";
    };
  };
  asset = assets.${stdenvNoCC.hostPlatform.system}
    or (throw "slack-cli: unsupported platform ${stdenvNoCC.hostPlatform.system}");
in
stdenvNoCC.mkDerivation {
  pname = "slack-cli";
  inherit version;

  src = fetchurl {
    url = "https://downloads.slack-edge.com/slack-cli/slack_cli_${version}_${asset.name}.tar.gz";
    inherit (asset) hash;
  };

  sourceRoot = ".";

  installPhase = ''
    runHook preInstall
    install -Dm755 bin/slack $out/bin/slack
    runHook postInstall
  '';

  meta = {
    description = "Slack の公式 CLI";
    homepage = "https://docs.slack.dev/tools/slack-cli";
    platforms = builtins.attrNames assets;
    mainProgram = "slack";
  };
}
