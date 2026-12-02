{ pkgs, lib, config, herdr-plugin-hunk, herdr-src, ... }:
let
  # プラグイン実体は nix store のパスとして link する。
  # store パスにする理由: 登録される実体が現在の home generation の内容に固定され、
  # リポジトリの配置場所（recruit と Linux コンテナで異なる）に依存しない同一の
  # nix 式で扱えるため。
  worktreeIncludePlugin = ./herdr-plugins/worktree-include;
  claudeTasksPlugin = ./herdr-plugins/claude-tasks;

  # hunk プラグインは flake input（flake=false のソースツリー）として取り込む。
  # in-repo の worktree-include と違いリモート由来なので、実体は flake.lock で
  # バージョン固定された store パスになる。
  hunkPlugin = herdr-plugin-hunk;

  # herdr の native agent session restore 用 Claude Code hook。
  # `herdr integration install claude` を使わない理由: settings.json は nix store への
  # read-only symlink なので書き込めず、書けても次の switch で消える。
  # flake input のソースから取る理由: herdr を上げるとスクリプトの版も自動で追従し、
  # `herdr integration status` が outdated にならない。
  # パスを herdr の既定と揃える理由: status は既定パスのファイルで導入状態を判定する。
  claudeHookPath = "${config.home.homeDirectory}/.claude/hooks/herdr-agent-state.sh";
in
{
  # プロファイル固有の config.toml 追記枠（_claude.extraPlugins と同じ方式）。
  # 共通設定の後ろに連結する理由: 前置すると extraConfig 末尾のテーブルヘッダに
  # 共通側先頭の top-level キー（onboarding 等）が飲み込まれるため。
  # 追記側は [terminal] 等のテーブルヘッダを自分で書くこと（ヘッダなしだと共通側
  # 末尾の [[keys.command]] 配下に飲み込まれる。共通側と同じテーブルを両方で
  # 定義すると TOML の重複テーブルエラーになる）。
  options._herdr.extraConfig = lib.mkOption {
    type = lib.types.lines;
    default = "";
    description = "プロファイル固有の herdr config.toml 追記（共通設定の後ろに連結）";
  };

  config = {
    home.file.".claude/hooks/herdr-agent-state.sh".source =
      "${herdr-src}/src/integration/assets/claude/herdr-agent-state.sh";

    # matcher とコマンド形式は herdr の installer（src/integration/claude_settings.rs）の出力に揃える。
    # ~/.claude-private 側の settings.json にも同じ hook が入るが、スクリプトは共通の 1 つでよい。
    _claude.extraHooks.SessionStart = [{
      matcher = "^(startup|resume|clear|compact|fork)$";
      hooks = [{
        type = "command";
        command = "bash '${claudeHookPath}' session";
        timeout = 10;
      }];
    }];

    # config.toml は herdr が通常書き込まないユーザー所有ファイルなので、plugins.json と違い
    # nix store への symlink として直接配置してよい（plugins.json は herdr 管理のため link 方式）。
    home.file.".config/herdr/config.toml".source = pkgs.writeText "herdr-config.toml" (
      builtins.readFile ./herdr-config.toml + config._herdr.extraConfig
    );

    # herdr の worktree-include plugin を宣言的に登録する。
    #
    # herdr はプラグインを config.toml では宣言できず、~/.config/herdr/plugins.json へ
    # `herdr plugin link` で登録する方式（レジストリは herdr が管理）。plugins.json を
    # home-manager で直接書くと herdr 側の書き込みと競合するため、activation から
    # `herdr plugin link` を呼ぶ。同一 plugin id は再 link で置換されるので冪等で、
    # 毎回の switch で実行しても安全。
    #
    # herdr server が起動していないと socket 越しの登録ができないため、socket の存在を
    # ゲートにした best-effort とする。失敗しても activation 全体は止めない
    # （次に server 起動中の switch で登録される）。
    home.activation.linkHerdrWorktreeInclude =
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        if [ -S "$HOME/.config/herdr/herdr.sock" ]; then
          ${pkgs.herdr}/bin/herdr plugin link "${worktreeIncludePlugin}" > /dev/null 2>&1 \
            || echo "warning: herdr plugin link に失敗しました（herdr server 未起動の可能性）" >&2
        fi
      '';

    # claude-tasks プラグインも同じ方式で登録する。python3 が PATH に必要で、タスクが出るのは
    # claude-code.nix の CLAUDE_CODE_ENABLE_TODO_TOOLS が有効なときだけ。
    home.activation.linkHerdrClaudeTasks =
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        if [ -S "$HOME/.config/herdr/herdr.sock" ]; then
          ${pkgs.herdr}/bin/herdr plugin link "${claudeTasksPlugin}" > /dev/null 2>&1 \
            || echo "warning: herdr plugin link (claude-tasks) に失敗しました（herdr server 未起動の可能性）" >&2
        fi
      '';

    # hunk プラグインも同じ方式（socket ゲート付き best-effort な link）で登録する。
    # link は plugin id 単位で冪等に置換されるため、毎回の switch で実行して安全。
    # 実行には python3（macOS 標準）と hunk（bun 経由: bunx hunkdiff）が PATH に必要。
    home.activation.linkHerdrHunk =
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        if [ -S "$HOME/.config/herdr/herdr.sock" ]; then
          ${pkgs.herdr}/bin/herdr plugin link "${hunkPlugin}" > /dev/null 2>&1 \
            || echo "warning: herdr plugin link (hunk) に失敗しました（herdr server 未起動の可能性）" >&2
        fi
      '';
  };
}
