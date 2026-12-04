# moshi-hook を nixpkgs ではなく自前パッケージ化する理由:
# moshi-hook はソース非公開でビルド済みバイナリのみ配布（cdn.getmoshi.app）されており、
# nixpkgs にも存在しない。そのため buildGoModule は使えず、公式配布の darwin arm64 バイナリを
# fetchurl で取得して wrap する。バージョン追従は brew と異なり手動（version と hash の更新）。
#
# 古い version をピンし続けられない理由:
# cdn.getmoshi.app は旧リリースを残さず削除する（v0.2.x 系は全て 404）。
# fetchurl の出力は固定出力派生なので GC 対象になり、nixpkgs 更新で
# この derivation のハッシュが変わると再ビルド = 再ダウンロードが走る。
# その時点で CDN から消えていると switch 全体が落ちるため、
# 「動いているから放置」はできず、最新版へ追従し続ける必要がある。
# 最新 version は https://cdn.getmoshi.app/hook/latest/version.txt で取得でき、
# sha256 は同リリースの checksums.txt に載っている。
{ lib, stdenvNoCC, fetchurl, darwin }:

let
  # プラットフォームごとに version を分ける理由: Mac の版を上げると、moshi-claude/ 配下の
  # register.ts と SKILL.md を installer 出力から取り直す必要がある（home/private/default.nix 参照）。
  # linux-pc に入れるためだけに Mac 側の取り直しまで巻き込まないよう、Mac は今の版に留めている。
  # Mac の 0.4.60 は CDN から消えているが、fetchurl の出力は hash だけで決まり store に残っているので再取得されない。
  releases = {
    aarch64-darwin = {
      version = "0.4.60";
      asset = "Darwin_arm64";
      sha256 = "2929595c7cceed3c56beeebb3a1b4dd0376565fb4a21ff2deb41b37614630e69";
    };
    x86_64-linux = {
      version = "0.4.73";
      asset = "Linux_x86_64";
      sha256 = "200c67d70332553c1db993ad42707e919d9470b3bbb99f85477ff25969252dfb";
    };
  };
  release = releases.${stdenvNoCC.hostPlatform.system}
    or (throw "moshi-hook: unsupported platform ${stdenvNoCC.hostPlatform.system}");
in
stdenvNoCC.mkDerivation {
  pname = "moshi-hook";
  inherit (release) version;

  src = fetchurl {
    url = "https://cdn.getmoshi.app/hook/v${release.version}/moshi-hook_${release.asset}.tar.gz";
    inherit (release) sha256;
  };

  # GoReleaser 配布の tarball はサブディレクトリを持たずファイルが直下に並ぶため sourceRoot を明示する。
  sourceRoot = ".";

  # Apple Silicon は arm64 バイナリに署名を要求する。GoReleaser 配布物は未署名のことがあり、
  # そのままだと実行時に SIGKILL されるため ad-hoc 署名を付与する。
  # Linux 版は静的リンクの Go バイナリなので autoPatchelfHook は要らない。
  nativeBuildInputs = lib.optionals stdenvNoCC.hostPlatform.isDarwin [ darwin.autoSignDarwinBinariesHook ];

  installPhase = ''
    runHook preInstall
    install -Dm755 moshi-hook $out/bin/moshi-hook
    # brew formula 同様に moshi エイリアスも張る。
    ln -s moshi-hook $out/bin/moshi
    runHook postInstall
  '';

  meta = {
    description = "Moshi notification hook daemon for Claude Code and other CLI agents";
    homepage = "https://getmoshi.app";
    platforms = builtins.attrNames releases;
    mainProgram = "moshi-hook";
  };
}
