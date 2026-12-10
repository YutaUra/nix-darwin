# prebuilt binary（overlays/logq.nix の方式）を使わない理由: リリース v0.4.6 は forma からの
# 改名前のため、バイナリ名が forma で sculta-mcp も無い。依存が小さくソースビルドでも軽い。
#
# 更新するときは rev と hash（`nix flake prefetch github:wrong-nebula/sculta/<rev>`）、
# version を書き換え、cargoHash は lib.fakeHash にしてビルドエラーが出す値に差し替える。
{ lib, rustPlatform, fetchFromGitHub }:

rustPlatform.buildRustPackage {
  pname = "sculta";
  version = "0.4.6-unstable-2026-12-09";

  src = fetchFromGitHub {
    owner = "wrong-nebula";
    repo = "sculta";
    rev = "00e82449f6bc806a746f0d839e329c84250fed1c";
    hash = "sha256-6HqDK/P/jxDCOum/TkwQ8QhTtDcFAObfVSR7arzuzkY=";
  };

  cargoHash = "sha256-igUGUuTde9lFLZKsaK0gn76h42FuegEM1kRfr6RZAgE=";

  # 上流の CI で回っているテストを、ここでも回す必要はないため省く。
  doCheck = false;

  meta = {
    description = "Pure-Rust 3D modeling engine for AI agents (CLI and MCP server)";
    homepage = "https://github.com/wrong-nebula/sculta";
    license = lib.licenses.gpl3Plus;
    mainProgram = "sculta";
    platforms = lib.platforms.linux;
  };
}
