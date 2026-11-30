# ソースからビルドせず release の配布版を使う理由: Nix 内ビルドだと CI で施した
# Developer ID 署名・公証が無い .app になり、Gatekeeper の扱いが変わるため。
# 更新時は version と hash を書き換える（hash は `nix store prefetch-file <url>` で取得）。
{ stdenvNoCC, fetchurl, unzip }:

stdenvNoCC.mkDerivation rec {
  pname = "live-todo";
  version = "0.5.3";

  # dmg ではなく zip を使う理由: dmg の展開には hdiutil が要り、sandbox 内で使えない。
  src = fetchurl {
    url = "https://github.com/yutaura-dev/live-todo/releases/download/v${version}/live-todo-${version}-arm64-mac.zip";
    hash = "sha256-+ItOxBtaIGJRiPwgKARSF9FatGTJZnOVcqRoG5qcOew=";
  };

  nativeBuildInputs = [ unzip ];

  # zip の直下が live-todo.app なので、.app ごと扱えるよう展開先をそのまま使う。
  sourceRoot = ".";

  # fixupPhase を走らせない理由: strip 等で .app 内を書き換えるとコード署名が壊れ、
  # hardened runtime の Electron が起動時に kill されるため。
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/Applications
    cp -R live-todo.app $out/Applications/
    runHook postInstall
  '';

  meta = {
    description = "live-todo desktop app";
    homepage = "https://github.com/yutaura-dev/live-todo";
    platforms = [ "aarch64-darwin" ];
  };
}
