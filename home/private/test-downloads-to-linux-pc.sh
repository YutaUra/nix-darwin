#!/usr/bin/env bash
# downloads-to-linux-pc の振る舞いテスト。実行: bash home/private/test-downloads-to-linux-pc.sh home/private/downloads-to-linux-pc.sh
# 送り先は手元のディレクトリに、tailscale は経路を返すだけの偽物に差し替える。
set -u
SCRIPT="$1"
PASS=0; FAIL=0
assert() { # assert <説明> <条件式...>
  local desc="$1"; shift
  if "$@"; then PASS=$((PASS+1)); echo "ok: $desc"
  else FAIL=$((FAIL+1)); echo "NG: $desc"; fi
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export DOWNLOADS_DIR="$WORK/Downloads"
export STATE_DIR="$WORK/state"
export REMOTE_TARGET="$WORK/remote/"
export MAX_BYTES_OFF_LAN=1000
export TAILSCALE="$WORK/fake-tailscale"
export HEIC_CACHE_DIR="$WORK/heic-cache"
mkdir -p "$DOWNLOADS_DIR" "$WORK/remote" "$HEIC_CACHE_DIR"
cat > "$TAILSCALE" <<'EOF'
#!/usr/bin/env bash
echo "$FAKE_PING_OUTPUT"
EOF
chmod +x "$TAILSCALE"
export FAKE_PING_OUTPUT="pong from linux-pc (100.64.0.1) via DERP(tok) in 80ms"

run() { bash "$SCRIPT" > /dev/null 2>&1; sleep 0.05; }
sent() { test -f "$WORK/remote/$1"; }
not_sent() { test ! -e "$WORK/remote/$1"; }
big() { head -c 2000 /dev/zero > "$DOWNLOADS_DIR/$1"; }

# --- 1. 入れた時点で Downloads にあったファイルは送らない ---
echo old > "$DOWNLOADS_DIR/old.txt"
sleep 0.05
run
assert "初回の実行では既存のファイルを送らない" not_sent old.txt

# --- 2. その後に追加されたファイルを送る ---
echo new > "$DOWNLOADS_DIR/new.txt"
run
assert "追加されたファイルを送る" sent new.txt

# --- 3. 一度送ったファイルは次の実行で送り直さない ---
rm -f "$WORK/remote/new.txt"
run
assert "送ったファイルを送り直さない" not_sent new.txt

# --- 4. ダウンロード途中のファイルは送らず、名前が確定したら送る ---
echo partial > "$DOWNLOADS_DIR/movie.mp4.crdownload"
echo partial > "$DOWNLOADS_DIR/doc.pdf.part"
run
assert "Chrome のダウンロード途中のファイルは送らない" not_sent movie.mp4.crdownload
assert "Firefox のダウンロード途中のファイルは送らない" not_sent doc.pdf.part
mv "$DOWNLOADS_DIR/movie.mp4.crdownload" "$DOWNLOADS_DIR/movie.mp4"
run
assert "名前が確定したら送る" sent movie.mp4

# --- 5. 隠しファイルは送らない ---
echo x > "$DOWNLOADS_DIR/.DS_Store"
run
assert ".DS_Store は送らない" not_sent .DS_Store

# --- 6. LAN の外では大きいファイルを送らず、小さいファイルだけ送る ---
big outside-big.bin
echo small > "$DOWNLOADS_DIR/outside-small.txt"
run
assert "LAN の外では上限を超えるファイルを送らない" not_sent outside-big.bin
assert "LAN の外でも小さいファイルは送る" sent outside-small.txt

# --- 7. LAN の中なら大きいファイルも送る ---
export FAKE_PING_OUTPUT="pong from linux-pc (100.64.0.1) via 192.168.1.20:41641 in 2ms"
big home-big.bin
run
assert "LAN の中では大きいファイルも送る" sent home-big.bin

# --- 8. 直接つながっていても相手がグローバル IP なら LAN の外とみなす ---
export FAKE_PING_OUTPUT="pong from linux-pc (100.64.0.1) via 203.0.113.5:41641 in 30ms"
big p2p-big.bin
run
assert "グローバル IP 経由の直結では大きいファイルを送らない" not_sent p2p-big.bin

# --- 9. 送れなかったファイルは、あとで送り直さない ---
chmod 500 "$WORK/remote"
echo fail > "$DOWNLOADS_DIR/offline.txt"
run
chmod 700 "$WORK/remote"
run
assert "失敗したファイルは次の実行で送り直さない" not_sent offline.txt

# --- 10. heic-to-jpeg が作る symlink は実体を送る ---
echo jpeg > "$HEIC_CACHE_DIR/photo.jpeg"
ln -s "$HEIC_CACHE_DIR/photo.jpeg" "$DOWNLOADS_DIR/photo.jpeg"
run
assert "heic-to-jpeg の symlink は実体のファイルとして送る" test -f "$WORK/remote/photo.jpeg" -a ! -L "$WORK/remote/photo.jpeg"

# --- 11. それ以外を指す symlink はたどらない（秘密鍵などを送ってしまわないため） ---
echo secret > "$WORK/id_ed25519"
ln -s "$WORK/id_ed25519" "$DOWNLOADS_DIR/key"
run
assert "heic-to-jpeg の置き場以外を指す symlink は送らない" not_sent key

echo "---- PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
