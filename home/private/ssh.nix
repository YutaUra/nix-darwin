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
    # 自宅 Linux PC。sudo を Touch ID で承認する（pam_ssh_agent_auth）ために、
    # 1Password のエージェントを転送する。
    # Host * で 1Password を使わない理由: エージェントに鍵が 8 本あり、全部を順に試すと
    # MaxAuthTries に当たって他のホストで接続が切られるため。IdentitiesOnly で 1 本に絞る。
    matchBlocks.linux-pc = {
      identityFile = "~/.ssh/linux-pc-sudo.pub";
      identitiesOnly = true;
      forwardAgent = true;
      extraOptions.IdentityAgent = ''"~/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"'';
    };
  };

  # IdentityFile に公開鍵を置く理由: 秘密鍵は 1Password の中にしか無く、
  # ssh はこの公開鍵と一致する鍵だけをエージェントから選んで使う。
  home.file.".ssh/linux-pc-sudo.pub".text =
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICtvBM6f9/Fw+uqY5oqTazpv2Y070HZtP201Chw4BjYF linux-pc sudo\n";
}
