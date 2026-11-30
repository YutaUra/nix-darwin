# 上流の postPatch が go 行を nixpkgs の Go (1.27.4) に書き換えると toolchain go1.27.4 と同版になり、
# Go が toolchain 行を冗長と見なして -mod=readonly 下で "updates to go.mod needed" で落ちる。
# 壊れる条件は nixpkgs 側の Go の版で決まるため、beads の rev を戻しても直らない。
# 上流の postPatch が toolchain 行も扱うようになったら削除する。
_final: prev: {
  # beads は補完を足すだけのラッパーで、Go のビルドは beads-unwrapped 側で行われる。
  beads-unwrapped = prev.beads-unwrapped.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      go mod edit -toolchain=none
    '';
  });
}
