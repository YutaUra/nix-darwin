# Mac の ~/Downloads に増えたファイルを linux-pc の ~/inbox/mac-downloads に送る（linux-pc の Claude Code に読ませるため）。
# 本体は downloads-to-linux-pc.sh。テスト: bash home/private/test-downloads-to-linux-pc.sh home/private/downloads-to-linux-pc.sh
# Syncthing を使わない理由: 双方向の同期と常駐が前提で、片方向に足していくだけの用途には部品が多すぎるため。
{ config, lib, pkgs, ... }:
let
  downloads-to-linux-pc = pkgs.writeShellApplication {
    name = "downloads-to-linux-pc";
    # macOS の /usr/bin/rsync（openrsync）を使わない理由: linux-pc 側の rsync 3 との組み合わせで
    # オプションの対応が食い違うことがあるため、両側を nixpkgs の rsync に揃える。
    runtimeInputs = [ pkgs.rsync ];
    text = builtins.readFile ./downloads-to-linux-pc.sh;
  };
  logFile = "${config.home.homeDirectory}/Library/Logs/downloads-to-linux-pc.log";
in
{
  launchd.agents.downloads-to-linux-pc = {
    enable = true;
    config = {
      ProgramArguments = [ (lib.getExe downloads-to-linux-pc) ];
      WatchPaths = [ "${config.home.homeDirectory}/Downloads" ];
      # ダウンロード中は Downloads が何度も変わるので、起動の間隔を空ける。
      ThrottleInterval = 10;
      EnvironmentVariables.PATH = "/usr/bin:/bin:/usr/sbin:/sbin";
      StandardOutPath = logFile;
      StandardErrorPath = logFile;
    };
  };
}
