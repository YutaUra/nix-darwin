# inbox-upload: iPhone などから tailnet 経由で写真を受け取り、Claude Code が読める場所に置く。
{ lib, buildGoModule }:
buildGoModule {
  pname = "inbox-upload";
  version = "0.1.0";
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./go.mod
      ./upload.html
      (lib.fileset.fileFilter (file: file.hasExt "go") ./.)
    ];
  };
  vendorHash = null;
  meta.mainProgram = "inbox-upload";
}
