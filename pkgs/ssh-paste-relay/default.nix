# ssh-paste-relay: 接続先への ssh の貼り付けに含まれる手元のファイルを転送し、パスを置き換える。
{ lib, stdenvNoCC, python3, makeWrapper }:
stdenvNoCC.mkDerivation {
  pname = "ssh-paste-relay";
  version = "0.1.0";
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [ ./ssh_paste_relay.py ./test_ssh_paste_relay.py ];
  };
  nativeBuildInputs = [ makeWrapper ];
  nativeCheckInputs = [ python3 ];
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    python3 -m unittest test_ssh_paste_relay.py
    runHook postCheck
  '';
  installPhase = ''
    runHook preInstall
    install -Dm644 ssh_paste_relay.py $out/libexec/ssh-paste-relay/ssh_paste_relay.py
    makeWrapper ${lib.getExe python3} $out/bin/ssh-paste-relay \
      --add-flags $out/libexec/ssh-paste-relay/ssh_paste_relay.py
    runHook postInstall
  '';
  meta.mainProgram = "ssh-paste-relay";
}
