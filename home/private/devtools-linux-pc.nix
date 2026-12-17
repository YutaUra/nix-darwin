{ config, lib, pkgs, ... }:
let
  devtools-linux-pc = pkgs.writeShellApplication {
    name = "devtools-linux-pc";
    text = builtins.readFile ./devtools-linux-pc.sh;
  };
  logFile = "${config.home.homeDirectory}/Library/Logs/devtools-linux-pc.log";
in
{
  launchd.agents.devtools-linux-pc = {
    enable = true;
    config = {
      ProgramArguments = [ (lib.getExe devtools-linux-pc) ];
      RunAtLoad = true;
      KeepAlive = true;
      # linux-pc が落ちている間や Mac がオフラインの間に、短い間隔で再接続を繰り返さないようにする。
      ThrottleInterval = 30;
      EnvironmentVariables.PATH = "/usr/bin:/bin:/usr/sbin:/sbin";
      StandardOutPath = logFile;
      StandardErrorPath = logFile;
    };
  };
}
