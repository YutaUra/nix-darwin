# macOS のスクリーンショットを ~/Screenshots に直接保存し、保存したパスをクリップボードに入れる。
{ config, pkgs, lib, ... }:
let
  dir = "${config.home.homeDirectory}/Screenshots";
  copyPath = pkgs.writeShellApplication {
    name = "screenshot-path-to-clipboard";
    text = builtins.readFile ./screenshot/screenshot-path-to-clipboard.sh;
  };
in
{
  targets.darwin.defaults."com.apple.screencapture" = {
    # defaults で書くだけでは保存されず、デスクトップに戻ってしまう（サンドボックス内の screencaptureui が
    # 書き込みを許されていないため）。マシンごとに最初の 1 回だけ、Cmd+Shift+5 →「オプション」→
    # 「その他の場所…」で ~/Screenshots を選んで許可する。値はそのとき macOS が書く形（~ 始まり）に揃え、
    # switch のたびに別の形へ書き戻して許可とずれないようにする。
    location = "~/Screenshots";
    # サムネイルを出さない理由: 出ている間の画像は TemporaryItems（macOS が保護する一時フォルダ）にあり、
    # ターミナルにドラッグしても子プロセスの Claude Code からは読めず（Operation not permitted）、
    # ドラッグで取り出すと保存先にも残らないため。
    show-thumbnail = false;
  };

  home.activation.createScreenshotsDir = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run mkdir -p ${lib.escapeShellArg dir}
  '';

  # 保存先を監視し、新しい画像のパスを Claude Code やシェルに貼れる形でクリップボードに入れる。
  launchd.agents.screenshot-path-to-clipboard = {
    enable = true;
    config = {
      ProgramArguments = [
        "${copyPath}/bin/screenshot-path-to-clipboard"
        dir
        "${config.xdg.stateHome}/screenshot-path-to-clipboard/last"
      ];
      WatchPaths = [ dir ];
    };
  };
}
