# login-relay: CLI のログイン待ちを Slack の #linux-pc-auth に知らせ、スレッドへの本人の返信を受け取る。
# Slack app の定義は同じディレクトリの manifest.json（slack CLI で app を作り直すときに使う）。
{ lib, python3Packages, channel, owner }:
python3Packages.buildPythonApplication {
  pname = "login-relay";
  version = "0.1.0";
  pyproject = true;
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [ ./pyproject.toml ./login_relay ./tests ];
  };
  build-system = [ python3Packages.setuptools ];
  dependencies = [ python3Packages.slack-sdk ];
  nativeCheckInputs = [ python3Packages.pytestCheckHook ];
  makeWrapperArgs = [
    "--set-default" "LOGIN_RELAY_CHANNEL" channel
    "--set-default" "LOGIN_RELAY_OWNER" owner
  ];
  meta.mainProgram = "login-relay";
}
