{ config, ... }: {
  programs.ssh = {
    enable = true;
    # home-manager 既定の Host * ブロックを出さない理由: 手書きだった ~/.ssh/config を
    # 挙動を変えずに移すため（既定値は ForwardAgent や ControlMaster などを暗黙に足す）。
    enableDefaultConfig = false;
    # colima が VM への SSH 設定を書き出すファイル。colima start は ~/.ssh/config に
    # この Include が無いと追記しようとするので、宣言側に入れておく。
    includes = [ "${config.home.homeDirectory}/.colima/ssh_config" ];
    matchBlocks.secondary = {
      hostname = "macbook-air-secondary";
      user = "yutaura";
      identityFile = "~/.ssh/id_ed25519";
    };
  };
}
