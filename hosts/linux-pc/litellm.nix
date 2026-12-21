{ config, lib, pkgs, ... }:

let
  user = "yutaura";
  # META_API_KEY と LITELLM_MASTER_KEY を書く。Nix に書かない理由: このリポジトリは公開されていて、store も誰でも読めるため。
  # /var/lib に置かない理由: 同じユーザーで動く opencode にも LITELLM_MASTER_KEY を渡すため。
  # LiteLLM 用 DB を使うときは、ここに DATABASE_URL と LITELLM_SALT_KEY も書く（下の litellm-postgres-password 参照）。
  envFile = "${config.users.users.${user}.home}/.config/litellm/env";
  # 既定の 5432 にしない理由: 開発用 compose の postgres がデフォルトで使う番号で、アプリ開発のときにぶつかる。
  postgresPort = 9343;
  prisma = pkgs.python3Packages.prisma;
  prismaSchema = pkgs.writeText "litellm-schema.prisma" (
    lib.replaceStrings
      [ ''provider = "prisma-client-py"'' ]
      [ ''provider = "prisma-client-py"
  output = "/run/litellm/prisma"'' ]
      (builtins.readFile "${config.services.litellm.package}/lib/python3.14/site-packages/litellm/proxy/schema.prisma")
  );
  prismaSetup = pkgs.writeShellApplication {
    name = "litellm-prisma-setup";
    runtimeInputs = [ pkgs.bash pkgs.coreutils pkgs.nodejs_22 pkgs.openssl ];
    text = ''
      set -euo pipefail

      cacheDir=/var/lib/litellm/prisma-cli/debian-openssl-3.0.x
      runtimeCliDir=/run/litellm/prisma-cli/debian-openssl-3.0.x
      runtimeEngineDir="$runtimeCliDir/node_modules/@prisma/engines"
      clientDir=/run/litellm/prisma

      install -d "$cacheDir"
      cd "$cacheDir"
      PRISMA_BINARY_CACHE_DIR="$cacheDir" \
        env -u PRISMA_QUERY_ENGINE_BINARY -u PRISMA_SCHEMA_ENGINE_BINARY \
        npm install --force --no-save prisma@5.17.0

      engineDir="$cacheDir/node_modules/prisma/node_modules/@prisma/engines"
      if [ ! -f "$engineDir/query-engine-debian-openssl-3.0.x" ]; then
        engineDir="$cacheDir/node_modules/@prisma/engines"
      fi

      chmod a+rx \
        "$engineDir/query-engine-debian-openssl-3.0.x" \
        "$engineDir/schema-engine-debian-openssl-3.0.x"

      install -d "$runtimeEngineDir"
      install -m 0755 \
        "$engineDir/query-engine-debian-openssl-3.0.x" \
        "$runtimeEngineDir/query-engine-debian-openssl-3.0.x"
      install -m 0755 \
        "$engineDir/schema-engine-debian-openssl-3.0.x" \
        "$runtimeEngineDir/schema-engine-debian-openssl-3.0.x"

      rm -rf "$clientDir"
      install -d "$clientDir"
      cp -r ${prisma}/lib/python3.13/site-packages/prisma/. "$clientDir/"
      chmod -R u+rwX "$clientDir"
      rm -f "$clientDir/schema.prisma"
      cp ${prismaSchema} /run/litellm/prisma-cli/schema.prisma
      PRISMA_QUERY_ENGINE_BINARY="$runtimeEngineDir/query-engine-debian-openssl-3.0.x" \
      PRISMA_SCHEMA_ENGINE_BINARY="$runtimeEngineDir/schema-engine-debian-openssl-3.0.x" \
        ${prisma}/bin/prisma generate --schema=/run/litellm/prisma-cli/schema.prisma
    '';
  };
in
{
  # LiteLLM の DB。Admin UI・virtual key・spend ログに必要で、DB なしでは予算の強制もできない。
  # LiteLLM は Prisma の PostgreSQL プロトコル前提で、SQLite/MySQL 等はサポートされない。
  services.postgresql = {
    enable = true;
    # enableTCPIP は有効にしない理由: listen_addresses が localhost になり、LAN や tailnet からは届かないため。
    # TCP は 127.0.0.1:postgresPort の md5 パスワード認証（module の既定ルール）で受ける。
    ensureDatabases = [ "litellm" ];
    ensureUsers = [
      {
        name = "litellm";
        # マイグレーションでテーブルを作るので DB の所有者にする。所有者でないと PG15+ では public スキーマに作れない。
        ensureDBOwnership = true;
      }
    ];
    settings = {
      port = postgresPort;
      # 個人利用の負荷に合わせ、既定（shared_buffers 128MB / max_connections 100）から下げる。
      shared_buffers = "32MB";
      # LiteLLM の接続プール既定 10/worker に native pool とマイグレーション用の直接接続が加わるため、余裕を持たせる。
      max_connections = 50;
    };
  };

  # opencode などのコーディングエージェントから使う LLM の中継。http://127.0.0.1:9342/v1
  services.litellm = {
    enable = true;
    # 既定の 8080 にしない理由: 開発サーバーがよく使う番号で、アプリ開発のときにぶつかる。
    port = 9342;
    environmentFile = envFile;
    environment = {
      HOME = "/var/lib/litellm";
      LITELLM_MIGRATION_DIR = "/run/litellm/migrations";
    };
    settings = {
      model_list = [
        {
          model_name = "muse-ember-1.1";
          # reasoning_effort を書かない理由: Muse Ember は省略時の既定が最大の "max" のため。
          litellm_params = {
            model = "meta/muse-ember-1.1";
            api_key = "os.environ/META_API_KEY";
          };
        }
      ];
      # 127.0.0.1 だけの待ち受けでも鍵を掛ける理由: この PC の他のユーザーやコンテナのプロセスに、従量課金の API を使わせないため。
      general_settings.master_key = "os.environ/LITELLM_MASTER_KEY";
      # Admin UI / API で追加したモデルや設定を DB に保存する。ファイルの model_list は従来通り併用される。
      # DATABASE_URL が env ファイルに無い間は DB なしで動き、この設定は効かない。
      general_settings.store_model_in_db = true;
    };
  };

  # DB ユーザーのパスワードは Nix に書けない（公開リポジトリで、store も誰でも読める）ため、
  # env ファイルの DATABASE_URL から取り出して PostgreSQL に設定する。
  # DATABASE_URL が未設定なら何もしない（DB なしモードのまま）。env ファイルを書き換えて
  # litellm-postgres-password と litellm を再起動すれば、パスワードのローテーションもできる。
  # パスワードは URL に埋め込むため英数字のみにする（openssl rand -hex 32 推奨）。
  # DATABASE_URL と PostgreSQL ロールのパスワードを同期する。DB やテーブルは変更しない。
  systemd.services.litellm-postgres-password = {
    description = "LiteLLM 用 PostgreSQL ユーザーのパスワードを同期する";
    after = [ "postgresql.service" "postgresql-setup.service" ];
    requires = [ "postgresql.service" "postgresql-setup.service" ];
    before = [ "litellm.service" ];
    wantedBy = [ "litellm.service" ];
    unitConfig.ConditionPathExists = envFile;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      pw=$(${pkgs.gnused}/bin/sed -n 's|^DATABASE_URL=postgresql://litellm:\([^@]*\)@.*|\1|p' ${envFile})
      if [ -z "$pw" ]; then
        exit 0
      fi
      ${pkgs.util-linux}/bin/runuser -u postgres -- ${config.services.postgresql.finalPackage}/bin/psql -p ${toString postgresPort} -v ON_ERROR_STOP=1 -tAc "ALTER USER litellm PASSWORD '$pw'"
    '';
  };

  systemd.services.litellm = {
    # 起動時にモデルの対応表を取りに行くため。取れないと同梱の表になり、新しいモデルの情報が欠ける。
    # DB があるときは postgresql-setup（DB・ユーザーの作成）の完了を待ってから起動する。
    after = [ "network-online.target" "postgresql.service" "postgresql-setup.service" ];
    wants = [ "network-online.target" "postgresql.service" "postgresql-setup.service" ];
    # 鍵を置く前に switch しても、起動の失敗を繰り返さないようにする。
    unitConfig.ConditionPathExists = envFile;
    serviceConfig = {
      Restart = "always";
      RestartSec = 10;
      ExecStartPre = lib.mkAfter [ "${prismaSetup}/bin/litellm-prisma-setup" ];
      # Prisma の ELF engine を DynamicUser から実行するため、PrivateUsers
      # だけを無効化する。DynamicUser と ProtectSystem は維持する。
      PrivateUsers = lib.mkForce false;
      RuntimeDirectory = lib.mkAfter [
        "litellm/prisma-cli"
        "litellm/migrations"
        "litellm/prisma"
      ];
      ProtectSystem = "strict";
    };
    path = [
      pkgs.nodejs_22
      # prisma 0.15.0 は npm install 時に PATH 上の `sh` を spawn する。
      # NixOS の systemd PATH には nodejs だけでは shell が含まれない。
      pkgs.bash
      # Python Prisma は実行時に `openssl version` で platform を判定する。
      pkgs.openssl
    ];

    environment = {
      PRISMA_USE_GLOBAL_NODE = "true";
      # Prisma CLI 5.17.0 は NixOS 用 engine の checksum を配布していないため、
      # 404 を migration の失敗として扱わない。
      PRISMA_ENGINES_CHECKSUM_IGNORE_MISSING = "1";
      # NixOS 用 engine 自体も配布されていないため、Prisma が提供する
      # glibc/OpenSSL 3 用 engine を npm install 時に取得させる。
      PRISMA_CLI_BINARY_TARGETS = "debian-openssl-3.0.x";
      PRISMA_BINARY_CACHE_DIR = "/var/lib/litellm/prisma-cli/debian-openssl-3.0.x";
      PRISMA_QUERY_ENGINE_BINARY = "/run/litellm/prisma-cli/debian-openssl-3.0.x/node_modules/@prisma/engines/query-engine-debian-openssl-3.0.x";
      PRISMA_SCHEMA_ENGINE_BINARY = "/run/litellm/prisma-cli/debian-openssl-3.0.x/node_modules/@prisma/engines/schema-engine-debian-openssl-3.0.x";
      PYTHONPATH = "/run/litellm";
    };
  };
}
