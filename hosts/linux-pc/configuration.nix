# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page, on
# https://search.nixos.org/options and in the NixOS manual (`nixos-help`).

{ config, pkgs, ... }:

let
  user = "yutaura";
  home = config.users.users.${user}.home;
  # ログインシェルと同じく、systemd のサービスからもユーザーのコマンド（home-manager で入れたもの）を使うため。
  userProfile = config.home-manager.users.${user}.home.profileDirectory;
  tailnetDomain = "tailac853a.ts.net";
  tailscaleExe = pkgs.lib.getExe config.services.tailscale.package;
  # tailscale serve で公開する Service（svc: を除いた名前）と転送先。
  tailscaleServices = {
    grafana = "http://127.0.0.1:${toString config.services.grafana.settings.server.http_port}";
    playwright = "http://127.0.0.1:9323";
    files = "http://127.0.0.1:${toString publicHtmlPort}";
    upload = "http://127.0.0.1:${toString inboxUploadPort}";
    # OpenPaper の待ち受けは 127.0.0.1:29880 固定（home/linux-pc/openpaper.nix）。
    openpaper = "http://127.0.0.1:29880";
    # T3 Code の待ち受けは 127.0.0.1:9344 固定（home/linux-pc/t3code.nix）。
    t3code = "http://127.0.0.1:9344";
    # 個人の agent と話す Web App。常駐の設定は、アプリのリポジトリが持つ。
    factory = "http://127.0.0.1:9350";
    # TP-Link の hub（Easy Smart Switch）の管理画面。HTTP しか話さない。
    # IP は hub 側で固定していて、Deco の DHCP の範囲（.50 以上）の外にあるので衝突しない。
    sg108e = "http://192.168.68.2:80";
    sg105e = "http://192.168.68.3:80";
  };
  # datasource の provisioning で uid を指定していないため、Grafana が名前から作った値。
  grafanaPrometheusUid = "PBFA97CFB590B2093";
  publicHtmlPort = 9340;
  inboxUploadPort = 9341;
in
{
  imports =
    [ # Include the results of the hardware scan.
      ./hardware-configuration.nix
      ./claude-failure-triage.nix
      ./github-runner.nix
      ./litellm.nix
      ./nixos-switch.nix
      ./steam.nix
    ];

  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  # 起動メニューと /boot に残す世代数。古い世代は nix.gc が消すが、/boot（1GB）は
  # カーネル更新のたびに埋まっていくので、こちらでも上限を置く。
  boot.loader.systemd-boot.configurationLimit = 20;
  # 起動メニューでカーネル引数を書き換えられると init=/bin/sh で root が取れるため塞ぐ。
  boot.loader.systemd-boot.editor = false;

  networking.hostName = "linux-pc"; # Define your hostname.
  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Enable networking
  networking.networkmanager.enable = true;

  # 有線（eno1）と Wi-Fi（wlp131s0）が同じサブネットにいるため、既定（arp_ignore=0）では
  # 両方の NIC がお互いの IP の ARP にも応答する（ARP flux）。後から届いた Wi-Fi の応答で
  # ルーターが有線の IP を Wi-Fi の MAC に結び付け、戻りパケットが rpfilter で捨てられて
  # 約 10 秒の通信断が数分おきに起きていた。
  # Wi-Fi を切って解決しない理由: 有線が切れたときのフォールバックとして残しておきたいため。
  boot.kernel.sysctl = {
    "net.ipv4.conf.all.arp_ignore" = 1;
    "net.ipv4.conf.default.arp_ignore" = 1;
    "net.ipv4.conf.all.arp_announce" = 2;
    "net.ipv4.conf.default.arp_announce" = 2;
  };

  # Set your time zone.
  time.timeZone = "Asia/Tokyo";

  # Select internationalisation properties.
  i18n.defaultLocale = "ja_JP.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "ja_JP.UTF-8";
    LC_IDENTIFICATION = "ja_JP.UTF-8";
    LC_MEASUREMENT = "ja_JP.UTF-8";
    LC_MONETARY = "ja_JP.UTF-8";
    LC_NAME = "ja_JP.UTF-8";
    LC_NUMERIC = "ja_JP.UTF-8";
    LC_PAPER = "ja_JP.UTF-8";
    LC_TELEPHONE = "ja_JP.UTF-8";
    LC_TIME = "ja_JP.UTF-8";
  };

  # Enable the GNOME Desktop Environment.
  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;

  # Configure keymap in X11
  services.xserver.xkb = {
    layout = "jp";
    variant = "";
  };

  # Enable CUPS to print documents.
  services.printing.enable = true;

  # Enable sound with pipewire.
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    # If you want to use JACK applications, uncomment this
    # jack.enable = true;
  };

  # Enable touchpad support (enabled default in most desktopManager).
  # services.libinput.enable = true;

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.${user} = {
    isNormalUser = true;
    description = "YutaUra";
    extraGroups = [ "networkmanager" "wheel" "docker" ];
    # ユーザーの systemd（moshi-hook など）を SSH の接続が無いときも動かし続ける。
    linger = true;
    shell = pkgs.zsh;
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEw9Sk+tw+buJpNfeIi//+u6n/H8GAd9AwzI/QyaxrA0"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICtvBM6f9/Fw+uqY5oqTazpv2Y070HZtP201Chw4BjYF"
      # iPhone の Moshi アプリの鍵（Mac の ~/.ssh/authorized_keys の moshi と同じ）
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINXeyMU3MHQW+/K/xWWkb3bEkqm+Yv+1zxOpPmnS+Z0F"
    ];
    packages = with pkgs; [
    #  thunderbird
    ];
  };

  # rootless Docker にしない理由: ソケットが /run/user/<uid>/docker.sock に移り、
  # compose で /var/run/docker.sock を固定パスでマウントする構成が合わなくなるうえ、
  # コンテナから host.docker.internal 経由でホストの開発サーバーに届かない（host loopback 無効が既定）ため。
  # Mac のように colima の VM を挟まないのは、Linux ならホストで直接動かせるため。
  # docker グループは root と同等で、sudo の Touch ID 承認を迂回できる。それでも受け入れる理由:
  # gh のトークンや .env.local などの重要な秘密はもともとユーザー権限で読め、
  # rootful で新たに届くのは監視用の秘密とシステム設定だけだから。
  # 他人のコードを動かす self-hosted runner には、この dockerd を渡さない。
  virtualisation.docker.enable = true;
  # compose の ports: "5432:5432" のように IP を省いた公開を、既定で localhost だけにする。
  # NixOS の firewall で塞がない理由: Docker は iptables に自前のルールを先に差し込むため、
  # 公開したポートは networking.firewall を素通りして LAN（Wi-Fi）から届いてしまう。
  # 他の機器から使いたいポートは、compose 側で "100.x.y.z:5432:5432" のように IP を明示して開く。
  virtualisation.docker.daemon.settings.ip = "127.0.0.1";

  # corepack が落とす pnpm 12 の pnpm-native など、一般的な Linux 向けに動的リンクされた
  # バイナリを動かすため。npm で配られる oxlint や turbo のようなネイティブバイナリも同じ。
  # 個別に patchelf しない理由: corepack や npm が版ごとに落とし直すので、当てても消える。
  # nixpkgs の pnpm を使わない理由: packageManager で固定した版と一致させられない。
  programs.nix-ld.enable = true;
  # Playwright が落とす chromium-headless-shell が DT_NEEDED で要求するライブラリ（既定の nix-ld に無いもの）。
  # devShell で LD_LIBRARY_PATH に渡さない理由: その中で起動する Nix 製のプログラムにも効き、
  # 別の版のライブラリを読み込ませて壊すことがある。nix-ld なら Nix 外のバイナリにだけ効く。
  # nixpkgs の playwright-driver.browsers を使わない理由: npm の playwright と版（ブラウザのリビジョン）を
  # 揃え続ける必要があり、リポジトリごとに版が違うと合わせきれない。
  programs.nix-ld.libraries = with pkgs; [
    glib
    nspr
    nss
    at-spi2-atk
    at-spi2-core
    dbus
    libx11
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxrandr
    libxcb
    libxkbcommon
    libgbm
    expat
    alsa-lib
  ];

  # ログインシェルを zsh にするには、システム側でも有効にして /etc/shells に登録する必要がある。
  programs.zsh.enable = true;

  # Install firefox.
  programs.firefox.enable = true;

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;

  # Mac の Ghostty は TERM=xterm-ghostty で接続してくる。Ghostty のシェル統合の ssh ラッパーを通らない接続
  # （スクリプトや他のクライアントから入ったとき）でも zsh が画面を描けるよう、terminfo を入れておく。
  # bubblewrap と socat は Claude Code の bash の sandbox が使う。bubblewrap は setuid にせず
  # user namespace で動かす（NixOS は security.allowUserNamespaces が既定で有効で、足す設定は無い）。
  environment.systemPackages = [ pkgs.ghostty.terminfo pkgs.bubblewrap pkgs.socat ];

  # List packages installed in system profile.
  # You can use https://search.nixos.org/ to find more packages (and options).
  # environment.systemPackages = with pkgs; [
  #   vim # Do not forget to add an editor to edit configuration.nix! The Nano editor is also installed by default.
  #   wget
  # ];

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  # List services that you want to enable:

  # Enable the OpenSSH daemon.
  services.openssh = {
    enable = true;
    settings.PasswordAuthentication = false;
    settings.KbdInteractiveAuthentication = false;
    # Mac がスリープすると切れた接続が残り、9333 番が空かずトンネルをつなぎ直せないため、早めに切る。
    # 全体に効かせない理由: 対話の SSH まで、Mac の短いスリープで切れるようになるため。
    extraConfig = ''
      Match User devtools-tunnel
        ClientAliveInterval 15
        ClientAliveCountMax 3
      Match all
    '';
  };

  # Mac の Chrome を 9333 番に転送してくる専用ユーザー（home/private/devtools-linux-pc.sh）。
  # 普段のユーザーでつながない理由: 無人でつなぐ鍵に、シェルや他の転送まで許さないため。
  users.users.devtools-tunnel = {
    isSystemUser = true;
    group = "devtools-tunnel";
    openssh.authorizedKeys.keys = [
      ''restrict,port-forwarding,permitlisten="127.0.0.1:9333",permitopen="127.0.0.1:1" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEw9Sk+tw+buJpNfeIi//+u6n/H8GAd9AwzI/QyaxrA0''
    ];
  };
  users.groups.devtools-tunnel = { };

  services.tailscale.enable = true;

  # PC ごと落ちた・ネットワークから外れたことは PC の中からは通知できないので、
  # healthchecks.io に 1 分ごとに ping し、途絶えたら向こうから Slack に通知させる。
  # Ping URL は知っていれば誰でも「生きている」と偽れるため、公開リポジトリに置かず PC 上のファイルから読む。
  systemd.services.healthcheck-ping = {
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      DynamicUser = true;
      LoadCredential = "ping-url:/var/lib/healthcheck/ping-url";
    };
    script = ''
      ${pkgs.curl}/bin/curl -fsS -m 10 --retry 3 -o /dev/null "$(cat "$CREDENTIALS_DIRECTORY/ping-url")"
    '';
  };
  systemd.timers.healthcheck-ping = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "1min";
      OnUnitActiveSec = "1min";
    };
  };
  networking.firewall.trustedInterfaces = [ "tailscale0" ];

  # iPhone の Moshi から mosh でつなぐ。openFirewall を切る理由: UDP 60000-61000 を LAN に開ける必要はなく、
  # 届くのは信頼済みの tailscale0 経由だけでよいため。
  programs.mosh = {
    enable = true;
    openFirewall = false;
  };

  services.xserver.desktopManager.xfce.enable = true;
  services.xrdp = {
    enable = true;
    openFirewall = false;
    # startxfce4 を直接渡さない理由: 自動ログインした GNOME の WAYLAND_DISPLAY を systemd のユーザー環境から引き継ぎ、
    # XFCE が GNOME の画面に描かれて RDP が真っ暗になる。
    defaultWindowManager = "${pkgs.writeShellScript "xrdp-xfce-session" ''
      unset WAYLAND_DISPLAY
      export GDK_BACKEND=x11
      exec ${pkgs.xfce4-session}/bin/startxfce4
    ''}";
  };

  systemd.sleep.settings.Sleep = {
    AllowSuspend = "no";
    AllowHibernation = "no";
    AllowHybridSleep = "no";
    AllowSuspendThenHibernate = "no";
  };

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
    persistent = true;
  };
  # auto-optimise-store（ビルドのたびに重複をまとめる）にしない理由: rebuild が遅くなるため。
  nix.optimise = {
    automatic = true;
    dates = [ "weekly" ];
  };

  security.pam.sshAgentAuth = {
    enable = true;
    authorizedKeysFiles = [ "/etc/ssh/authorized_keys.d/%u" ];
  };
  security.pam.services.sudo.sshAgentAuth = true;

  services.prometheus.exporters.node.enable = true;

  # Claude Code のセッション数（対話 / remote-control 経由 / print）と使用メモリを、
  # node_exporter の textfile collector 経由で Prometheus に出す。
  services.prometheus.exporters.node = {
    enabledCollectors = [ "textfile" ];
    extraFlags = [ "--collector.textfile.directory=/var/lib/node-exporter-textfile" ];
  };
  systemd.tmpfiles.rules = [
    "d /var/lib/node-exporter-textfile 0755 root root -"
    # Mac の ssh-paste-relay が貼り付けのたびに転送してくるファイル。置き場が膨らみ続けないよう 7 日で消す。
    "e ${home}/.cache/ssh-paste - - - 7d"
    # public-html-index が配信するディレクトリ。
    "d ${home}/public_html 0755 ${user} users -"
    # inbox-upload が iPhone から受け取った写真の置き場。元は iPhone にあるので 30 日で消す。
    "d ${home}/inbox 0700 ${user} users 30d"
  ];
  systemd.services.claude-session-metrics = {
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.writeShellApplication {
        name = "claude-session-metrics";
        runtimeInputs = [ pkgs.procps pkgs.gawk pkgs.coreutils pkgs.getent ];
        text = builtins.readFile ./claude-session-metrics.sh;
      }}/bin/claude-session-metrics /var/lib/node-exporter-textfile/claude_code.prom";
    };
  };
  systemd.timers.claude-session-metrics = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "30s";
      OnUnitActiveSec = "15s";
      AccuracySec = "1s";
    };
  };
  # コンテナごとの CPU・メモリ・ネットワークを Prometheus に出す。
  # Docker 自身の metrics-addr を使わない理由: dockerd のエンジンの値だけで、コンテナごとの値が無いため。
  services.cadvisor = {
    enable = true;
    # 既定の 8080 にしない理由: 開発サーバーがよく使う番号で、compose の公開ポートとぶつかる。
    port = 9338;
    extraOptions = [
      "--docker_only=true"
      # NixOS の dockerd は自前の containerd を起動していて、ソケットが既定の /run/containerd に無い。
      # 指定しないと Docker の factory の登録に失敗し、コンテナ名やイメージが付かない cgroup の値しか取れない。
      "--containerd=/run/docker/containerd/containerd.sock"
      # 全ラベルを出さない理由: compose が付けるラベル（設定のハッシュや作業ディレクトリなど）まで
      # 系列のラベルになり、保存する系列が増えるため。ダッシュボードで使う 2 つだけにする。
      "--store_container_labels=false"
      "--whitelisted_container_labels=com.docker.compose.project,com.docker.compose.service"
    ];
  };

  services.prometheus = {
    enable = true;
    retentionTime = "30d";
    globalConfig.scrape_interval = "15s";
    scrapeConfigs = [
      {
        job_name = "node";
        static_configs = [
          { targets = [ "127.0.0.1:${toString config.services.prometheus.exporters.node.port}" ]; }
        ];
      }
      {
        job_name = "cadvisor";
        static_configs = [
          { targets = [ "127.0.0.1:${toString config.services.cadvisor.port}" ]; }
        ];
      }
    ];
  };

  services.grafana = {
    enable = true;
    settings = {
      server = {
        # 0.0.0.0 にしない理由: tailnet から Grafana のポートに直接届くと、下の auth.proxy が信頼する
        # Tailscale-User-Login ヘッダーを偽って誰にでもなりすませるため。tailscale serve 経由だけにする。
        http_addr = "127.0.0.1";
        # 既定の 3000 にしない理由: 開発サーバーがよく使う番号で、アプリ開発のときにぶつかる。
        http_port = 9339;
        root_url = "https://grafana.${tailnetDomain}/";
      };
      "auth.proxy" = {
        enabled = true;
        header_name = "Tailscale-User-Login";
        header_property = "username";
        auto_sign_up = true;
        whitelist = "127.0.0.1";
      };
      # tailnet には自分の端末しか参加していないため、自動で作るユーザーを Admin にする。
      # tailnet を他人と共有するときは Viewer に戻す。
      users.auto_assign_org_role = "Admin";
      # secret_key を直接書かない理由: このリポジトリは公開されているため。
      # 初回起動前に下の grafana-secret-key が PC 上で生成したファイルを読ませる。
      security.secret_key = "$__file{/var/lib/grafana/secret-key}";
    };
    provision.datasources.settings.datasources = [
      {
        name = "Prometheus";
        type = "prometheus";
        url = "http://127.0.0.1:${toString config.services.prometheus.port}";
        isDefault = true;
      }
    ];
    provision.dashboards.settings.providers = [
      {
        name = "linux-pc";
        options.path = pkgs.linkFarm "grafana-dashboards" [
          {
            # https://grafana.com/grafana/dashboards/1860 の revision 46
            name = "node-exporter-full.json";
            path = pkgs.fetchurl {
              name = "node-exporter-full-46.json";
              url = "https://grafana.com/api/dashboards/1860/revisions/46/download";
              hash = "sha256-5Y3cXcU11MkB+U2pZIvD49Wue2946Y4YW86LKJlhzqM=";
            };
          }
          {
            name = "claude-code.json";
            path =
              let
                ds = { type = "prometheus"; uid = grafanaPrometheusUid; };
                target = expr: legendFormat: { datasource = ds; inherit expr legendFormat; refId = "A"; };
                stat = id: title: x: expr: extra: {
                  inherit id title;
                  type = "stat";
                  datasource = ds;
                  gridPos = { h = 4; w = 8; inherit x; y = 0; };
                  targets = [ (target expr "") ];
                } // extra;
                series = id: title: y: expr: unit: {
                  inherit id title;
                  type = "timeseries";
                  datasource = ds;
                  gridPos = { h = 9; w = 24; x = 0; inherit y; };
                  targets = [ (target expr "{{kind}} / {{project}}") ];
                  fieldConfig.defaults.unit = unit;
                };
              in
              pkgs.writeText "claude-code.json" (builtins.toJSON {
                uid = "claude-code";
                title = "Claude Code (linux-pc)";
                schemaVersion = 39;
                refresh = "30s";
                time = { from = "now-24h"; to = "now"; };
                panels = [
                  (stat 1 "remote-control" 0 "claude_code_remote_control_up" {
                    fieldConfig.defaults.mappings = [
                      { type = "value"; options = { "0" = { text = "停止"; color = "red"; }; "1" = { text = "動作中"; color = "green"; }; }; }
                    ];
                  })
                  (stat 2 "セッション数" 8 "sum(claude_code_sessions)" { })
                  (stat 3 "セッションのメモリ" 16 "sum(claude_code_memory_bytes)" { fieldConfig.defaults.unit = "bytes"; })
                  (series 4 "セッション数（種類 / プロジェクト）" 4 "sum by (kind, project) (claude_code_sessions)" "short")
                  (series 5 "メモリ（種類 / プロジェクト）" 13 "sum by (kind, project) (claude_code_memory_bytes)" "bytes")
                ];
              });
          }
          {
            name = "docker.json";
            path =
              let
                ds = { type = "prometheus"; uid = grafanaPrometheusUid; };
                # 名前の無い系列は Docker 以外の cgroup（ルートなど）なので除く。
                sel = ''name!="",container_label_com_docker_compose_project=~"$project"'';
                stat = id: title: x: expr: unit: {
                  inherit id title;
                  type = "stat";
                  datasource = ds;
                  gridPos = { h = 4; w = 6; inherit x; y = 0; };
                  targets = [ { datasource = ds; inherit expr; refId = "A"; } ];
                  fieldConfig.defaults.unit = unit;
                };
                series = id: title: x: y: expr: unit: {
                  inherit id title;
                  type = "timeseries";
                  datasource = ds;
                  gridPos = { h = 9; w = 12; inherit x y; };
                  targets = [ { datasource = ds; inherit expr; legendFormat = "{{name}}"; refId = "A"; } ];
                  fieldConfig.defaults.unit = unit;
                };
              in
              pkgs.writeText "docker.json" (builtins.toJSON {
                uid = "docker";
                title = "Docker (linux-pc)";
                schemaVersion = 39;
                refresh = "30s";
                time = { from = "now-6h"; to = "now"; };
                templating.list = [
                  {
                    name = "project";
                    label = "compose プロジェクト";
                    type = "query";
                    datasource = ds;
                    query = { query = "label_values(container_start_time_seconds, container_label_com_docker_compose_project)"; refId = "project"; };
                    refresh = 2;
                    includeAll = true;
                    multi = true;
                    # compose 以外で起動したコンテナはラベルが空なので、All で空も含める。
                    allValue = ".*";
                    current = { text = [ "All" ]; value = [ "$__all" ]; };
                  }
                ];
                panels = [
                  (stat 1 "動いているコンテナ" 0 "count(container_start_time_seconds{${sel}}) or vector(0)" "short")
                  (stat 2 "CPU（コア数）" 6 "sum(rate(container_cpu_usage_seconds_total{${sel}}[$__rate_interval]))" "short")
                  (stat 3 "メモリ" 12 "sum(container_memory_working_set_bytes{${sel}})" "bytes")
                  (stat 4 "OOM（24 時間）" 18 "sum(increase(container_oom_events_total{${sel}}[24h])) or vector(0)" "short")
                  {
                    id = 5;
                    title = "コンテナ一覧";
                    type = "table";
                    datasource = ds;
                    gridPos = { h = 8; w = 24; x = 0; y = 4; };
                    targets = [
                      {
                        datasource = ds;
                        expr = "max by (name, image, container_label_com_docker_compose_project, container_label_com_docker_compose_service) (time() - container_start_time_seconds{${sel}})";
                        format = "table";
                        instant = true;
                        refId = "A";
                      }
                    ];
                    fieldConfig.defaults.unit = "s";
                    transformations = [
                      {
                        id = "organize";
                        options = {
                          excludeByName.Time = true;
                          indexByName = {
                            name = 0;
                            container_label_com_docker_compose_project = 1;
                            container_label_com_docker_compose_service = 2;
                            image = 3;
                            Value = 4;
                          };
                          renameByName = {
                            name = "コンテナ";
                            container_label_com_docker_compose_project = "compose プロジェクト";
                            container_label_com_docker_compose_service = "サービス";
                            image = "イメージ";
                            Value = "起動からの時間";
                          };
                        };
                      }
                    ];
                  }
                  (series 6 "CPU（コア数）" 0 12 "sum by (name) (rate(container_cpu_usage_seconds_total{${sel}}[$__rate_interval]))" "short")
                  (series 7 "メモリ" 12 12 "sum by (name) (container_memory_working_set_bytes{${sel}})" "bytes")
                  (series 8 "ネットワーク受信" 0 21 "sum by (name) (rate(container_network_receive_bytes_total{${sel}}[$__rate_interval]))" "Bps")
                  (series 9 "ネットワーク送信" 12 21 "sum by (name) (rate(container_network_transmit_bytes_total{${sel}}[$__rate_interval]))" "Bps")
                ];
              });
          }
          {
            name = "github-runner.json";
            path =
              let
                ds = { type = "prometheus"; uid = grafanaPrometheusUid; };
                target = expr: legendFormat: { datasource = ds; inherit expr legendFormat; refId = "A"; };
                stat = id: title: x: expr: unit: {
                  inherit id title;
                  type = "stat";
                  datasource = ds;
                  gridPos = { h = 4; w = 4; inherit x; y = 0; };
                  targets = [ (target expr "") ];
                  fieldConfig.defaults.unit = unit;
                };
                series = id: title: x: y: targets: unit: {
                  inherit id title targets;
                  type = "timeseries";
                  datasource = ds;
                  gridPos = { h = 8; w = 12; inherit x y; };
                  fieldConfig.defaults.unit = unit;
                };
              in
              pkgs.writeText "github-runner.json" (builtins.toJSON {
                uid = "github-runner";
                title = "GitHub Actions runner (linux-pc)";
                schemaVersion = 39;
                refresh = "30s";
                time = { from = "now-24h"; to = "now"; };
                panels = [
                  (stat 1 "動いている runner" 0 "sum(github_runner_up)" "short")
                  (stat 2 "実行中のジョブ" 4 "sum(github_runner_busy)" "short")
                  (stat 3 "ジョブ（24 時間）" 8 "round(sum(increase(github_runner_jobs_total[24h]))) or vector(0)" "short")
                  ((stat 4 "失敗（24 時間）" 12 ''round(sum(increase(github_runner_jobs_total{result!="Succeeded"}[24h]))) or vector(0)'' "short") // {
                    fieldConfig.defaults.thresholds = { mode = "absolute"; steps = [ { color = "green"; value = null; } { color = "red"; value = 1; } ]; };
                  })
                  (stat 5 "最後のジョブから" 16 "time() - max(github_runner_last_job_completed_timestamp_seconds)" "s")
                  ((stat 6 "OOM（24 時間）" 20 "round(sum(increase(github_runner_oom_kills_total[24h]))) or vector(0)" "short") // {
                    fieldConfig.defaults.thresholds = { mode = "absolute"; steps = [ { color = "green"; value = null; } { color = "red"; value = 1; } ]; };
                  })
                  {
                    id = 7;
                    title = "runner の状態";
                    type = "state-timeline";
                    datasource = ds;
                    gridPos = { h = 6; w = 24; x = 0; y = 4; };
                    # 停止 0・待機 1・実行中 2 を 1 本の帯で見せるため、up と busy を足している。
                    targets = [ (target "github_runner_up + github_runner_busy" "{{runner}}") ];
                    fieldConfig.defaults.mappings = [
                      { type = "value"; options = { "0" = { text = "停止"; color = "red"; }; "1" = { text = "待機"; color = "green"; }; "2" = { text = "実行中"; color = "blue"; }; }; }
                    ];
                  }
                  ((series 8 "ジョブ数（1 時間ごと）" 0 10 [ (target "sum by (result) (increase(github_runner_jobs_total[1h]))" "{{result}}") ] "short") // {
                    interval = "1h";
                    fieldConfig.custom = { drawStyle = "bars"; stacking.mode = "normal"; };
                  })
                  (series 9 "平均所要時間（1 時間ごと）" 12 10 [ (target "sum by (result) (increase(github_runner_job_duration_seconds_sum[1h])) / sum by (result) (increase(github_runner_jobs_total[1h]))" "{{result}}") ] "s")
                  (series 10 "CPU（コア数）" 0 18 [ (target "rate(github_runner_cpu_seconds_total[$__rate_interval])" "{{runner}}") ] "short")
                  (series 11 "メモリ" 12 18 [
                    (target "github_runner_memory_bytes" "{{runner}}")
                    ((target "max(github_runner_memory_limit_bytes)" "上限") // { refId = "B"; })
                  ] "bytes")
                ];
              });
          }
        ];
      }
    ];
    provision.alerting = {
      # url を直接書かない理由: Webhook の URL を知っていれば誰でもチャンネルに投稿でき、
      # このリポジトリは公開されているため。Grafana が provisioning を読むときに
      # 環境変数（下の EnvironmentFile で渡す）へ置き換える。
      contactPoints.settings = {
        apiVersion = 1;
        contactPoints = [
          {
            orgId = 1;
            name = "slack";
            receivers = [
              {
                uid = "slack";
                type = "slack";
                settings.url = "$SLACK_WEBHOOK_URL";
              }
            ];
          }
        ];
      };
      policies.settings = {
        apiVersion = 1;
        policies = [
          {
            orgId = 1;
            receiver = "slack";
            group_by = [ "grafana_folder" "alertname" ];
          }
        ];
      };
      rules.settings =
        let
          # 通知文で $values ではなく .Values を使う理由: Grafana は provisioning の読み込み時に
          # $名前 を環境変数として展開するため、$values が空文字に置き換わってしまう。
          mkRule =
            { uid, title, expr, op, threshold, pendingFor, summary, noDataState ? "OK" }:
            {
              inherit uid title noDataState;
              condition = "C";
              "for" = pendingFor;
              execErrState = "Error";
              annotations.summary = summary;
              data = [
                {
                  refId = "A";
                  relativeTimeRange = { from = 600; to = 0; };
                  datasourceUid = grafanaPrometheusUid;
                  model = { refId = "A"; inherit expr; instant = true; };
                }
                {
                  refId = "C";
                  datasourceUid = "__expr__";
                  model = {
                    refId = "C";
                    type = "threshold";
                    expression = "A";
                    conditions = [ { evaluator = { type = op; params = [ threshold ]; }; } ];
                  };
                }
              ];
            };
        in
        {
          apiVersion = 1;
          groups = [
            {
              orgId = 1;
              name = "linux-pc";
              folder = "linux-pc";
              interval = "1m";
              rules = [
                (mkRule {
                  uid = "linux-pc-cpu-temp";
                  title = "CPU 温度が高い";
                  expr = ''max(node_hwmon_temp_celsius{chip=~"platform_coretemp.*"})'';
                  op = "gt";
                  threshold = 90;
                  pendingFor = "5m";
                  summary = ''CPU 温度が {{ printf "%.1f" .Values.A.Value }}°C（90°C 超が 5 分続いた）'';
                })
                (mkRule {
                  uid = "linux-pc-nvme-temp";
                  title = "SSD の温度が高い";
                  expr = ''node_hwmon_temp_celsius{chip="nvme_nvme0",sensor="temp1"}'';
                  op = "gt";
                  threshold = 70;
                  pendingFor = "5m";
                  summary = ''NVMe の温度が {{ printf "%.1f" .Values.A.Value }}°C（70°C 超が 5 分続いた）'';
                })
                (mkRule {
                  uid = "linux-pc-disk-free";
                  title = "ディスクの空きが少ない";
                  expr = ''node_filesystem_avail_bytes{mountpoint="/"} / node_filesystem_size_bytes{mountpoint="/"} * 100'';
                  op = "lt";
                  threshold = 10;
                  pendingFor = "5m";
                  summary = ''/ の空きが {{ printf "%.1f" .Values.A.Value }}%（10% 未満）'';
                })
                (mkRule {
                  uid = "linux-pc-memory";
                  title = "メモリが足りない";
                  expr = "(1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes) * 100";
                  op = "gt";
                  threshold = 90;
                  pendingFor = "10m";
                  summary = ''メモリ使用率が {{ printf "%.1f" .Values.A.Value }}%（90% 超が 10 分続いた）'';
                })
                (mkRule {
                  uid = "linux-pc-node-down";
                  title = "node_exporter から値が取れない";
                  expr = ''up{job="node"}'';
                  op = "lt";
                  threshold = 1;
                  pendingFor = "5m";
                  summary = "Prometheus が node_exporter から値を取れていない（監視が止まっている）";
                  noDataState = "Alerting";
                })
                (mkRule {
                  uid = "linux-pc-github-runner-down";
                  title = "self-hosted runner が止まっている";
                  # min を取る理由: 1 台でも登録に失敗し続けていれば気づきたい（PAT の失効などで全台が同時に落ちる）。
                  expr = "min(github_runner_up)";
                  op = "lt";
                  threshold = 1;
                  # ジョブのたびに数秒だけ再起動で落ちるので、短い停止では鳴らさない。
                  pendingFor = "10m";
                  summary = "GitHub Actions の runner が 10 分以上待ち受けていない（PAT の失効や登録の失敗。journalctl -u 'github-runner-*' を見る）";
                  noDataState = "Alerting";
                })
                (mkRule {
                  uid = "linux-pc-claude-remote-control-down";
                  title = "claude remote-control が止まっている";
                  expr = "claude_code_remote_control_up";
                  op = "lt";
                  threshold = 1;
                  pendingFor = "5m";
                  summary = "claude-remote-control-personal が 5 分以上動いていない（claude.ai/code やアプリから personal のセッションを始められない）";
                  noDataState = "Alerting";
                })
                (mkRule {
                  uid = "linux-pc-claude-failure-triage-failed";
                  title = "失敗通知の分析が止まっている";
                  # そのまま state を見ない理由: 5 分ごとの起動のたびに failed が一瞬消え、続いた時間が数え直しになるため。
                  expr = ''max_over_time(node_systemd_unit_state{name="claude-failure-triage.service",state="failed"}[10m])'';
                  op = "gt";
                  threshold = 0;
                  pendingFor = "20m";
                  summary = "claude-failure-triage が続けて失敗している（journalctl -u claude-failure-triage で理由を確かめる。MCP の認可切れなら /mcp で認可し直す）";
                })
              ];
            }
          ];
        };
    };
  };
  # Slack の Webhook URL（SLACK_WEBHOOK_URL=...）。公開リポジトリに置けないので PC 上で一度だけ作る。
  # 先頭の - は、ファイルが無くても Grafana 自体は起動させるため（Slack への通知だけが失敗する）。
  systemd.services.grafana.serviceConfig.EnvironmentFile = "-/var/lib/grafana-secrets/alerting.env";
  systemd.services.grafana-secret-key = {
    wantedBy = [ "grafana.service" ];
    before = [ "grafana.service" ];
    serviceConfig.Type = "oneshot";
    script = ''
      f=/var/lib/grafana/secret-key
      if [ ! -s "$f" ]; then
        install -d -o grafana -g grafana -m 700 /var/lib/grafana
        (umask 077; ${pkgs.openssl}/bin/openssl rand -hex 32 > "$f")
        chown grafana:grafana "$f"
      fi
    '';
  };

  # https://<名前>.<tailnet>.ts.net で公開する。ポートで分けない理由: 番号を覚えられず、
  # hub 2 台の管理画面が同名の Cookie を使うため、同じホスト名だとセッションを上書きし合う。
  # Service host にはタグが要るので tag:linux-pc を付けている（Service 定義・ACL・タグは別リポジトリの Terraform）。
  # このマシン自身からは自分の Service に届かない（timeout）ので、動作は別の端末から確かめる。
  # services.tailscale.serve を使わない理由: その set-config 形式は「外は HTTPS・裏は HTTP」を書けず
  # （http:// だと 443 番で平文 HTTP を待ち受ける）、書ける raw 形式は deprecated のため。
  # serve reset から始めるのは、nix から消した Service を残さないため。
  systemd.services.tailscale-serve-services = {
    after = [ "tailscaled.service" ];
    wants = [ "tailscaled.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = [ "${tailscaleExe} serve reset" ]
        ++ pkgs.lib.mapAttrsToList
          (name: target: "${tailscaleExe} serve --service=svc:${name} --https=443 ${target}")
          tailscaleServices;
    };
  };

  # Claude Code（playwright-cli）が操作している Agent 用ブラウザを、iPhone などから見て
  # ログインなどを人が引き取れるようにする、playwright-cli 標準のダッシュボード。
  # 仮想画面 + VNC にしない理由: ダッシュボードは CDP の screencast で headless のままでも
  # 画面を映して操作を受け付けるため、Xvfb や VNC を常駐させなくて済む。
  # personal を拠点に、claude.ai/code や iPhone の Claude アプリから linux-pc の Claude Code を使う。
  # SSH の中で動かすと接続を切ったときに止まるので常駐させる。
  # 初回の確認（フォルダの信頼・Remote Control の有効化・spawn mode）は一度手で起動して ~/.claude.json に記録済み。
  systemd.services.claude-remote-control-personal = {
    # セッションから git / gh / playwright-cli / bun などを使えるよう、ログインシェルと同じ PATH にする。
    path = [ "/run/current-system/sw" userProfile ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      User = user;
      WorkingDirectory = "${home}/work/github.com/YutaUra/personal";
      ExecStart = "${pkgs.lib.getExe pkgs.claude-code} remote-control --spawn=same-dir --name personal";
      Restart = "always";
      RestartSec = 10;
    };
  };
  systemd.services.playwright-dashboard = {
    # systemd のサービスは PATH が最小限で、npx が中で起動する sh が見つからず落ちるため、
    # ログインシェルと同じくシステムとユーザーのプロファイルを PATH に入れる。
    path = [ "/run/current-system/sw" userProfile ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      User = user;
      WorkingDirectory = home;
      # playwright-cli は home-manager の claude-code.nix で入る node 付きのラッパーを使う。
      # 127.0.0.1 にしない理由: ループバックで待ち受けると DNS rebinding 対策で Host が localhost 以外の
      # リクエストを 403 にし、tailscale serve 経由（Host: playwright.<tailnet>.ts.net）で開けないため。
      # 0.0.0.0 でも 9323 番はファイアウォールで LAN に開けておらず、届くのは tailnet（tailscale0）からだけ。
      ExecStart = "${pkgs.lib.getExe (pkgs.callPackage ../../pkgs/playwright-cli.nix { })} show --port 9323 --host 0.0.0.0";
      Restart = "always";
      RestartSec = 10;
    };
  };
  # ~/public_html に置いた HTML などを、tailnet 内に https://files.<tailnet>.ts.net/ で公開する。
  # tailscale serve にディレクトリを直接配信させない理由: トップが名前順のファイル一覧にしかならず、
  # どの資料を開いたかも分からないため、検索と「最近見た」を出せない。
  systemd.services.public-html-index = {
    after = [ "systemd-tmpfiles-setup.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      # DynamicUser にしない理由: 本人しか読めない権限で置かれた資料を配信できなくなるため。
      User = user;
      ExecStart = "${pkgs.lib.getExe (pkgs.callPackage ../../pkgs/public-html-index { })} -root ${home}/public_html -state /var/lib/public-html-index/views.json -listen 127.0.0.1:${toString publicHtmlPort} -host files.${tailnetDomain}";
      StateDirectory = "public-html-index";
      StateDirectoryMode = "0700";
      Restart = "always";
      RestartSec = 10;
      # 配信に要らないホームの他のファイル（トークンなど）は、サーバーに不具合があっても読めないようにする。
      ProtectHome = "tmpfs";
      BindReadOnlyPaths = [ "${home}/public_html" ];
      ProtectSystem = "strict";
      PrivateTmp = true;
      NoNewPrivileges = true;
    };
  };

  # iPhone などから共有シートで写真を送り、Claude Code に読ませる受け口。https://upload.<tailnet>.ts.net/
  # Taildrop を使わない理由: linux-pc はタグ付きの端末なので、Taildrop の受け取り先になれないため。
  systemd.services.inbox-upload = {
    after = [ "systemd-tmpfiles-setup.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      # DynamicUser にしない理由: 受け取った写真を、Claude Code（本人のユーザー）が読めなくなるため。
      User = user;
      ExecStart = "${pkgs.lib.getExe (pkgs.callPackage ../../pkgs/inbox-upload { })} -root ${home}/inbox -listen 127.0.0.1:${toString inboxUploadPort} -host upload.${tailnetDomain} -allow-login ${config.home-manager.users.${user}.programs.git.settings.user.email} -heif-dec ${pkgs.libheif.bin}/bin/heif-dec";
      Restart = "always";
      RestartSec = 10;
      ProtectHome = "tmpfs";
      BindPaths = [ "${home}/inbox" ];
      ProtectSystem = "strict";
      PrivateTmp = true;
      NoNewPrivileges = true;
    };
  };

  # OpenPaper は 127.0.0.1 / localhost 以外の Host を拒否するので、tailscale serve の名前を許可する
  # （pkgs/openpaper/allowed-origins.patch）。home-manager 側ではなくここで渡すのは、tailnet の名前がここにあるため。
  home-manager.users.${user}.systemd.user.services.openpaper.Service.Environment = [
    "OPENPAPER_ALLOWED_ORIGINS=https://openpaper.${tailnetDomain}"
  ];

  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;

  # Copy the NixOS configuration file and link it from the resulting system
  # (/run/current-system/configuration.nix). This is useful in case you
  # accidentally delete configuration.nix.
  # system.copySystemConfiguration = true;

  # This option defines the first version of NixOS you have installed on this particular machine,
  # and is used to maintain compatibility with application data (e.g. databases) created on older NixOS versions.
  #
  # Most users should NEVER change this value after the initial install, for any reason,
  # even if you've upgraded your system to a new NixOS release.
  #
  # This value does NOT affect the Nixpkgs version your packages and OS are pulled from,
  # so changing it will NOT upgrade your system - see https://nixos.org/manual/nixos/stable/#sec-upgrading for how
  # to actually do that.
  #
  # This value being lower than the current NixOS release does NOT mean your system is
  # out of date, out of support, or vulnerable.
  #
  # Do NOT change this value unless you have manually inspected all the changes it would make to your configuration,
  # and migrated your data accordingly.
  #
  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "26.05"; # Did you read the comment?

}
