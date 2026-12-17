{ config, pkgs, ... }:

let
  user = "yutaura";
  home = config.users.users.${user}.home;
  userProfile = config.home-manager.users.${user}.home.profileDirectory;
  # 対象のリポジトリやプロンプトを Nix に書かない理由: このリポジトリは公開されているため。
  envFile = "${home}/.config/claude-failure-triage/env";
  triage = pkgs.writeShellApplication {
    name = "claude-failure-triage";
    runtimeInputs = [ pkgs.git pkgs.coreutils pkgs.claude-code ];
    text = builtins.readFile ./claude-failure-triage.sh;
  };
in
{
  # 対話セッションの /loop を常駐させない理由: 予定がセッションの中にしか無く、落ちると消え、30 日で期限も切れるため。
  systemd.services.claude-failure-triage = {
    # hook の node や gws を使えるよう、ログインシェルと同じ PATH にする。
    path = [ "/run/current-system/sw" userProfile ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    # ファイルの有無だけで、rebuild せずに始めたり止めたりするため。
    unitConfig.ConditionPathExists = envFile;
    serviceConfig = {
      Type = "oneshot";
      User = user;
      EnvironmentFile = envFile;
      ExecStart = pkgs.lib.getExe triage;
      # 短くしない理由: 分析の途中で止めると、着手の印だけが付いた通知が残り、次の回から対象外になるため。
      TimeoutStartSec = "1h";
      # 通知や対象サイトに紛れた指示に従ってしまっても、root 相当の操作と他の認証情報には届かせない。
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      # ~/.claude だけにしない理由: claude は ~/.claude.json を同じディレクトリでの rename で書き換えるため。
      ReadWritePaths = [ home ];
      PrivateTmp = true;
      InaccessiblePaths = [ "-/run/docker.sock" "-/run/user" "-${home}/.ssh" "-${home}/.aws" ];
    };
  };
  systemd.timers.claude-failure-triage = {
    wantedBy = [ "timers.target" ];
    # OnUnitInactiveSec にしない理由: ConditionPathExists で飛ばされると基準の時刻が進まず、以後起動しなくなるため。
    timerConfig.OnCalendar = "*:0/5";
  };

  services.prometheus.exporters.node = {
    enabledCollectors = [ "systemd" ];
    # Grafana のアラート（configuration.nix）で使う分だけにする。全ユニットだと系列が数百増えるため。
    extraFlags = [ "--collector.systemd.unit-include=claude-failure-triage\\.service" ];
  };
}
