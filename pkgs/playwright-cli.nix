# claude-code.nix（home-manager）と linux-pc の playwright-dashboard（NixOS）の両方から使うため、
# home-manager のモジュール内ではなくパッケージとして定義する。
{ lib, writeShellScriptBin, nodejs }:
# buildNpmPackage を使わない理由:
# v0.1.1 で頻繁に更新され、alpha 版 playwright 依存で npmDepsHash 維持コストが高い。
writeShellScriptBin "playwright-cli" ''
  # node を PATH にも入れる理由: npx と @playwright/cli は #!/usr/bin/env node で node を探すため、
  # node を絶対パスで起動するだけでは、node が PATH に無い環境（NixOS の linux-pc）で失敗する。
  export PATH=${nodejs}/bin:$PATH
  exec ${lib.getExe nodejs} ${lib.getExe' nodejs "npx"} --yes @playwright/cli@latest "$@"
''
