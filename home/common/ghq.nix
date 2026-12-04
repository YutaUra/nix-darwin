{ pkgs, config, ... }: {
  home.packages = [ pkgs.ghq ];

  # 既定の ~/ghq ではなく ~/work にする理由: これまで手で ~/work/github.com/<org>/<repo> に
  # clone してきた並びが ghq の並びと同じなので、既存のリポジトリをそのまま ghq の管理下に置ける。
  programs.git.settings.ghq.root = "${config.home.homeDirectory}/work";
}
