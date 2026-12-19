{ config, pkgs, ... }:

let
  user = "yutaura";
  nixosSwitch = pkgs.writeShellApplication {
    name = "nixos-switch";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gitMinimal
      pkgs.gnutar
      pkgs.util-linux
      config.system.build.nixos-rebuild
    ];
    text = builtins.readFile ./nixos-switch.sh;
  };
in
{
  # 常駐の AI アシスタントから、承認を受けたときだけ switch するための口。
  # sudoers に NOPASSWD を足さない理由: 手元の flake は普段のユーザーで書き換えられるので、
  # それを root で適用できると、同じユーザーで動くエージェントが root を取れてしまう。
  # ここでは GitHub の main に入ったコミットだけを適用する。
  systemd.services."nixos-switch@" = {
    description = "Apply commit %i of main to this machine";
    # switch の中で自分の unit が変わっても、走っている switch を止めない（system.autoUpgrade と同じ）。
    restartIfChanged = false;
    unitConfig.X-StopOnRemoval = false;
    path = [ config.nix.package.out config.programs.ssh.package ];
    environment = config.nix.envVars // {
      inherit (config.environment.sessionVariables) NIX_PATH;
      HOME = "/root";
      NIXOS_SWITCH_REPO = "https://github.com/YutaUra/nix-darwin";
      NIXOS_SWITCH_BRANCH = "main";
      NIXOS_SWITCH_HOST = config.networking.hostName;
    } // config.networking.proxy.envVars;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.lib.getExe nixosSwitch} %i";
      # 取り出した flake をほかのユーザーに書き換えられないよう、root だけが入れる場所に置く。
      StateDirectory = "nixos-switch";
      StateDirectoryMode = "0700";
    };
  };

  # スクリプトでも確かめる sha の形を polkit でも絞る理由: スクリプトの検証は unit が起動してから走るため、
  # 形の違うインスタンスはそもそも起動させない。stop や restart を許さない理由: 走っている switch を
  # 途中で止められると、設定が中途半端に切り替わったまま残るため。
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          subject.user == "${user}" &&
          action.lookup("verb") == "start" &&
          /^nixos-switch@[0-9a-f]{40}\.service$/.test(action.lookup("unit"))) {
        return polkit.Result.YES;
      }
    });
  '';
}
