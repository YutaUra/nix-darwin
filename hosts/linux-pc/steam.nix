{ config, lib, pkgs, ... }:

{
  # Moonlight + Sunshine にしない理由: Steam Link はタッチ操作の配置をゲームごとに選べ、iPhone 単体で遊びやすい。
  # openFirewall: 家の Wi-Fi では LAN で直接つなぐ方が Valve の中継より遅延が小さい。
  programs.steam = {
    enable = true;
    remotePlay.openFirewall = true;
  };

  # 無いと Steam が CPU での圧縮（libx264）に落ち、画質が荒くなる。
  # intel-vaapi-driver（i965）にしない理由: Arrow Lake の内蔵 GPU に対応していない。
  hardware.graphics.extraPackages = [ pkgs.intel-media-driver ];

  # Remote Play はデスクトップで動く Steam の画面を配信するため、起動後に GNOME へ入っておく。
  # PC の前の人がパスワード無しで使えるが、家に置くマシンなので受け入れる。
  # xrdp のセッションで Steam を動かさない理由: GPU での描画と映像圧縮が使えない。
  services.displayManager.autoLogin = {
    enable = true;
    user = "yutaura";
  };
  # 自動ログインした GNOME が tty1 の getty と取り合って落ちる問題の回避。
  # https://github.com/NixOS/nixpkgs/issues/103746
  systemd.services."getty@tty1".enable = false;
  systemd.services."autovt@tty1".enable = false;

  # makeAutostartItem にしない理由: xrdp の XFCE でも起動し、1 ユーザー 1 つしか動かない Steam を RDP 側に取られる。
  environment.etc."xdg/autostart/steam.desktop".text = ''
    [Desktop Entry]
    Type=Application
    Name=Steam
    Exec=${lib.getExe config.programs.steam.package} -silent
    OnlyShowIn=GNOME;
  '';

  # 放置でロックされると配信にもロック画面が映る。
  # システムの既定値にする理由: GNOME の設定画面から上書きできるようにするため。
  programs.dconf.profiles.user.databases = [
    {
      settings = {
        "org/gnome/desktop/screensaver".lock-enabled = false;
        "org/gnome/desktop/session".idle-delay = lib.gvariant.mkUint32 0;
      };
    }
  ];
}
