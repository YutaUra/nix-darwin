{ lib, pkgs, config, ... }: {
  imports = [
    ../common/git.nix
    ../common/shell-base.nix
    ../common/starship.nix
    ../common/claude-code.nix
    ../common/ghq.nix
    ../common/direnv.nix
    ../common/herdr.nix
    ../common/gws.nix
    ./sculta.nix
    ./openpaper.nix
    ./terra.nix
    ./opencode.nix
    ./t3code.nix
    # iPhone の Moshi に Claude Code の承認待ちや完了を通知する hook（Mac の private と共有）
    ../private/moshi-claude.nix
    # ~/.aws/config と aws CLI（Mac の private と共有）
    ../private/aws.nix
  ];

  # この PC に home-manager を入れた時点の版。上げると既存ファイルの扱いが変わるので、入れた後は変えない。
  home.stateVersion = "26.05";

  # git.nix の core.editor（code --wait）を上書きする理由: linux-pc には VS Code が無く、
  # SSH の中で git commit のエディタが開けないため。
  programs.git.settings.core.editor = lib.mkForce "vim";
  # git の https 認証にも gh のトークンを使う（gitCredentialHelper は既定で有効）。
  # SSH 鍵（Mac の 1Password の転送）にしない理由: iPhone の Moshi から入ったときは
  # 転送するエージェントが無く、linux-pc 上の Claude Code が clone も push もできなくなるため。
  programs.gh = {
    enable = true;
    settings.git_protocol = "https";
    # SSH の中には開けるブラウザが無く、xdg-open が候補を順に試して失敗するため、URL を表示するだけにする。
    settings.browser = "echo";
  };

  # herdr はペインの SSH_AUTH_SOCK に固定のリンク（herdr.sock.agent）を渡すが、リンクの向き先は
  # herdr サーバーを起動した SSH のソケットのままで、SSH を張り直して attach しても更新されない。
  # 古いソケットを指すと pam_ssh_agent_auth が鍵に届かず、sudo の Touch ID が出なくなる。
  # .zshrc に置かない理由: `ssh linux-pc herdr` のようにコマンド付きで入ると zsh は対話シェルに
  # ならず、.zshrc が読まれない。~/.ssh/rc は sshd がシェルやコマンドより先に毎回実行する。
  # エージェントを転送しない接続（iPhone の Moshi など）では張り替えず、直前のソケットを残す。
  home.file."ssh-rc" = {
    target = ".ssh/rc";
    text = ''
      if [ -S "$SSH_AUTH_SOCK" ] && [ -d "$HOME/.config/herdr" ]; then
        ln -sfn "$SSH_AUTH_SOCK" "$HOME/.config/herdr/herdr.sock.agent"
      fi
    '';
  };

  home.packages = [
    pkgs.vim
    pkgs.claude-code
    pkgs.herdr
    # Mac は macOS 標準の python3 で足りているが、NixOS には入っていない。
    # 常駐のアシスタントがグラフを画像にして見せるため、matplotlib と seaborn を入れておく。
    # pkgs.python3 と並べて足さない理由: 同じ bin/python3 を持つ 2 つが home.packages に入ると
    # buildEnv が collision で落ちる。withPackages の環境 1 つに置き換える。
    (pkgs.python3.withPackages (ps: [
      ps.matplotlib
      ps.seaborn
    ]))
    # playwright-cli が CDP で attach する Agent 用ブラウザ。Playwright が自分で落とすブラウザは
    # NixOS では共有ライブラリが解決できず起動しないため、nixpkgs の chromium を使う。
    pkgs.chromium
    pkgs.fd
    pkgs.ripgrep
    pkgs.jaq
    # devShell が node だけを持ち、pnpm は packageManager の版を corepack で入れる前提のリポジトリがある。
    # devShell の外でも node と pnpm を使えるようにする。
    # Mac の nodejs_22 に合わせない理由: 22 は 2027-04 に EOL で、26 が Active LTS のため。
    # 26 は corepack を同梱しなくなったので、単体の corepack を入れる（Mac の priority の上書きは不要）。
    pkgs.nodejs_26
    pkgs.corepack
    # Mac の private と同じく、Google AI Plus の枠を CLI（agy）で使う。
    pkgs.antigravity-cli
    # yutaura-private の skill が前提にする llm + llm-openai-decisions（Mac の private と同じもの）。
    # nixos-26.05 では依存が古くて作れないので、flake.nix の overlay で unstable から作ったものを使う。
    pkgs.llm-with-decisions
    # Slack の app を作る・動かす公式 CLI（Slack の plugin の skill が前提にする）。
    (pkgs.callPackage ../../pkgs/slack-cli.nix { })
    # ログイン待ちを知らせる個人の Slack のチャンネルと、返信を受け付ける本人の Slack ユーザー ID。
    (pkgs.callPackage ../../pkgs/login-relay {
      channel = "C0CTULG7A5U";
      owner = "U037XCSBSUS";
    })
  ];

  # Mac の private と同じく Opus 5.6 にする（理由は home/private/default.nix）。
  _claude.model = "claude-opus-5-6";

  # Mac の private と同じく yutaura-private を有効にする。home/private/default.nix ごと import しない理由:
  # gastown や launchd の moshi-hook など、Mac 専用の設定まで入ってしまうため。
  _claude.extraPlugins = {
    "yutaura-private@yutaura-marketplace" = true;
    "chrome-devtools-mcp@chrome-devtools-plugins" = true;
    "slack@slack" = true;
  };
  _claude.extraFiles."skills/photo-inbox/SKILL.md".source = ./claude-skills/photo-inbox/SKILL.md;
  _claude.extraFiles."skills/headless-login/SKILL.md".source = ./claude-skills/headless-login/SKILL.md;
  # skill だけに任せない理由: ログインは作業の途中で突然必要になり、skill を読まずに実行しがち。
  # 実行する直前に思い出させ、ユーザーが端末の前にいないときに通知が漏れないようにする。
  _claude.extraHooks.PreToolUse = [{
    matcher = "Bash";
    hooks = [{
      type = "command";
      command = lib.getExe (pkgs.writeShellApplication {
        name = "login-reminder";
        runtimeInputs = [ pkgs.jaq pkgs.gnugrep ];
        text = builtins.readFile ./login-reminder.sh;
      });
      timeout = 5;
    }];
  }];

  # linux-pc の chromium ではなく Mac の Chrome につなぐ理由: DevTools のコメント機能は headless では使えないため。
  # ポートは home/private/devtools-linux-pc.sh（Mac の Chrome を転送してくる）の linux_pc_port と揃える。
  home.file.".config/cd4a/config.json".text = builtins.toJSON {
    browserUrl = "http://127.0.0.1:9333";
  };

  # Mac の launchd agent と同じく moshi-hook のデーモン（Unix socket と Moshi への WebSocket）を常駐させる。
  # ログアウト中も herdr の中の Claude Code から通知できるよう、ホスト側で linger を有効にしている。
  systemd.user.services.moshi-hook = {
    Unit.Description = "moshi-hook daemon";
    Service = {
      ExecStart = "${config.home.profileDirectory}/bin/moshi-hook serve";
      Restart = "always";
      # serve は context 取得で herdr を呼ぶため、profile の bin を PATH に通す。
      Environment = [ "PATH=${config.home.profileDirectory}/bin:/run/current-system/sw/bin" ];
    };
    Install.WantedBy = [ "default.target" ];
  };
}
