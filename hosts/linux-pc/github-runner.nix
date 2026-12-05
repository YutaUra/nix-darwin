{ config, lib, pkgs, ... }:

let
  runnerNames = [ "linux-pc-1" "linux-pc-2" ];
  # 公開リポジトリに置けない fine-grained PAT（org の Self-hosted runners: Read and write）。
  # 登録トークンにしない理由: ephemeral はジョブごとに登録し直すため、1 時間で失効すると以降の登録が全て落ちる。
  tokenFile = "/var/lib/github-runner-secrets/token";
in
{
  services.github-runners = lib.genAttrs runnerNames (name: {
    enable = true;
    url = "https://github.com/yutaura-dev";
    inherit tokenFile;
    tokenType = "access";
    # ジョブごとに作業ディレクトリ（HOME も兼ねる）を消し、前のジョブの残骸や pnpm store を次に持ち越さない。
    ephemeral = true;
    # ジョブ途中で PC が落ちて GitHub 側に登録が残っても、同じ名前で登録し直せるようにする。
    replace = true;
    # AWS の self-hosted-aws と分け、移行中は workflow ごとに切り替えられるようにする。
    extraLabels = [ "self-hosted-linux-pc" ];

    # user を指定しない（DynamicUser）理由: 依存パッケージの postinstall などの任意コードも動くため、
    # 普段使いのユーザーや docker グループ（root 相当）を渡さない。そのため Docker を使うジョブは動かない。

    # モジュールが PATH に入れるのは bash / coreutils / git / tar / gzip / nix だけなので、
    # GitHub-hosted runner や AWS の AMI では前提になっているコマンドを足す。
    extraPackages = with pkgs; [
      curl
      diffutils
      findutils
      gawk
      gnugrep
      gnused
      jq
      openssh
      procps
      unzip
      which
      xz
      zstd
    ];

    # setup-node などが落とす Node は nix-ld が要るが、nix-ld の NIX_LD は sessionVariables にしか入らず systemd に届かない。
    extraEnvironment = {
      inherit (config.environment.sessionVariables) NIX_LD NIX_LD_LIBRARY_PATH;
    };

    serviceOverrides = {
      # ホストのネットワークを共有するため、塞がないと localhost の Grafana（auth.proxy のヘッダーを偽って Admin になれる）や
      # playwright のダッシュボード、tailnet・LAN にジョブから届く。
      # VM に入れない理由: 今のジョブは Node と pnpm だけで、危ないのはネットワークの経路だけだから。
      # 代わりにジョブ内の localhost のサーバー（Playwright の webServer など）にもつながらない。そういうジョブは VM に移す。
      # localhost などの名前ではなく CIDR で書く理由: systemd-run -p が名前を受け付けず、同じ制限を手で試せなくなる。
      IPAddressDeny = [
        "127.0.0.0/8"
        "::1/128"
        "169.254.0.0/16"
        "fe80::/10"
        "224.0.0.0/4"
        "ff00::/8"
        "10.0.0.0/8"
        "172.16.0.0/12"
        "192.168.0.0/16"
        "100.64.0.0/10"
        "fc00::/7"
      ];
      # 名前解決は Tailscale の MagicDNS なので、その 2 つだけ通す（Allow は Deny より優先される）。
      IPAddressAllow = [
        "100.100.100.100"
        "fd7a:115c:a1e0::53"
      ];

      # ジョブが重くても普段の作業を止めないよう、上限を置いて優先度を下げる。
      # 8G は AWS の m*g.large と同じ。これより絞ると Chromium を起動するジョブが落ちる。
      MemoryMax = "8G";
      CPUQuota = "400%";
      CPUWeight = 20;
      IOWeight = 20;
    };
  });

  systemd.services.github-runner-metrics = {
    serviceConfig = {
      Type = "oneshot";
      StateDirectory = "github-runner-metrics";
      ExecStart = "${pkgs.writeShellApplication {
        name = "github-runner-metrics";
        runtimeInputs = [ pkgs.coreutils pkgs.gawk pkgs.jq config.systemd.package ];
        text = builtins.readFile ./github-runner-metrics.sh;
      }}/bin/github-runner-metrics /var/lib/node-exporter-textfile/github_runner.prom /var/lib/github-runner-metrics ${lib.escapeShellArgs runnerNames}";
    };
  };
  systemd.timers.github-runner-metrics = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "30s";
      OnUnitActiveSec = "15s";
      AccuracySec = "1s";
    };
  };
}
