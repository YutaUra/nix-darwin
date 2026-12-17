# public-html-index: ~/public_html を配信し、トップに検索・最近見た・最近更新の一覧を出す。
{ lib, buildGoModule }:
buildGoModule {
  pname = "public-html-index";
  version = "0.1.0";
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./go.mod
      ./index.html.tmpl
      (lib.fileset.fileFilter (file: file.hasExt "go") ./.)
    ];
  };
  vendorHash = null;
  meta.mainProgram = "public-html-index";
}
