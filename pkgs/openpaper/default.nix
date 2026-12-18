# OpenPaper: HTML/CSS ベースのデザインキャンバスと、Paper 互換の MCP サーバー。
# npm に公開されていないので、GitHub のソースからビルドする。
#
# 更新するときは rev と hash（`nix flake prefetch github:arshit09/OpenPaper/<rev>`）、version を書き換え、
# npmDepsHash は lib.fakeHash にしてビルドエラーが出す値に差し替える。
{ lib, buildNpmPackage, fetchFromGitHub, nodejs_26, makeWrapper }:

buildNpmPackage {
  pname = "openpaper";
  version = "0.8.1-unstable-2026-12-06";

  src = fetchFromGitHub {
    owner = "arshit09";
    repo = "OpenPaper";
    rev = "e67942199c314871a0f75d7e979b5bbcc73c5013";
    hash = "sha256-tsKvjjHNwhiFsQgjwIKmQBgvP+P8+1bG8craKF8svKs=";
  };

  # 127.0.0.1 / localhost 以外の Host と Origin を許可できるようにする（tailscale serve 経由で開くため）。
  # 上流に提案中: https://github.com/arshit09/OpenPaper/issues/1 。取り込まれたらこのパッチを消す。
  patches = [ ./allowed-origins.patch ];

  npmDepsHash = "sha256-7jTjWFJRfGR6KRg3fatESOI87LZm33QRYjuodfqQh+w=";
  nodejs = nodejs_26;
  nativeBuildInputs = [ makeWrapper ];

  # 既定の installPhase（npm pack）を使わない理由: サーバーの dist は依存を bundle せず、
  # ルートの node_modules から実行時に読む（esbuild の external）。pack すると dist だけになり起動できない。
  installPhase = ''
    runHook preInstall
    mkdir -p $out/lib/openpaper
    cp -r package.json node_modules packages $out/lib/openpaper/
    # apps/editor は dist に取り込み済みでコピーしないので、そこを指す workspace の symlink が切れる。
    find $out/lib/openpaper/node_modules -xtype l -delete
    makeWrapper ${lib.getExe nodejs_26} $out/bin/openpaper \
      --add-flags $out/lib/openpaper/packages/server/dist/cli.js
    runHook postInstall
  '';

  meta = {
    description = "Open-source, AI-first design canvas built on HTML/CSS, with a Paper-compatible MCP server";
    homepage = "https://github.com/arshit09/OpenPaper";
    license = lib.licenses.mit;
    mainProgram = "openpaper";
    platforms = lib.platforms.linux;
  };
}
