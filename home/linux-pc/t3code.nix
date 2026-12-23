# T3 Code のサーバーを常駐させ、Claude Code や OpenCode のスレッドをブラウザや iPhone から操作できるようにする。
# 画面は tailscale serve で https://t3code.<tailnet>.ts.net/ に出す（hosts/linux-pc/configuration.nix）。
# 初回は `t3 pair` でペアリング用のトークンを出し、URL のホストを上の名前に置き換えて開く。
{ pkgs, config, ... }:
{
  home.packages = [ pkgs.t3code ];

  systemd.user.services.t3code = {
    Unit.Description = "T3 Code server";
    Service = {
      # t3 自身の `up` / `service` で登録しない理由: t3 が自分で落とした版を動かすサービスになり、Nix で入れた版と二重管理になるため。
      # --tailscale-serve を使わない理由: ほかの Service と同じく tailscale-serve-services が serve reset から作り直すので、
      # t3 が自分で足した設定は消える。待ち受けは 127.0.0.1 に限り、tailnet からは tailscale serve 経由だけにする。
      ExecStart = "${config.home.profileDirectory}/bin/t3 serve --host 127.0.0.1 --port 9344 --no-browser ${config.home.homeDirectory}/work";
      Restart = "always";
      RestartSec = 10;
      # スレッドから claude / opencode / git / gh を起動するため、profile の bin を PATH に通す。
      Environment = [ "PATH=${config.home.profileDirectory}/bin:/run/current-system/sw/bin" ];
    };
    Install.WantedBy = [ "default.target" ];
  };
}
