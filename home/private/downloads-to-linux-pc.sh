#!/usr/bin/env bash
# Mac の ~/Downloads に新しく増えたファイルを、linux-pc の ~/inbox/mac-downloads に送る。
# launchd の WatchPaths で Downloads が変わるたびに起動される（home/private/downloads-to-linux-pc.nix）。
# 確実に届けることは目指さない。送れなかったファイルは、あとで送り直さず諦める。
set -euo pipefail

DOWNLOADS_DIR="${DOWNLOADS_DIR:-$HOME/Downloads}"
STATE_DIR="${STATE_DIR:-$HOME/.local/state/downloads-to-linux-pc}"
REMOTE_HOST="${REMOTE_HOST:-linux-pc}"
REMOTE_TARGET="${REMOTE_TARGET:-yutaura@$REMOTE_HOST:inbox/mac-downloads/}"
# 外出先（テザリングなど）で大きいファイルを勝手に送り、回線を圧迫しないための上限。
MAX_BYTES_OFF_LAN="${MAX_BYTES_OFF_LAN:-$((20 * 1024 * 1024))}"
TAILSCALE="${TAILSCALE:-/Applications/Tailscale.app/Contents/MacOS/Tailscale}"
HEIC_CACHE_DIR="${HEIC_CACHE_DIR:-$HOME/.cache/heic-to-jpeg}"

marker="$STATE_DIR/last-run"
next_marker="$STATE_DIR/next-run"
mkdir -p "$STATE_DIR"

# 初回は目印を置くだけにする。入れた時点で Downloads にあるファイルまで送らないため。
if [ ! -e "$marker" ]; then
  touch "$marker"
  exit 0
fi

# 走査の前に次の目印を置く。走査中に増えたファイルを次の実行で拾うため。
touch "$next_marker"

# 変更時刻（mtime）ではなく ctime で比べる理由: ダウンロードの完了は .crdownload などからの
# 改名で、mtime は書き込み中の時刻のまま変わらない。mtime だと、改名の前に走った実行が目印を
# 進めたとき、完了したファイルが目印より古く見えて送られないため。改名や移動では ctime が更新される。
candidates=()
while IFS= read -r -d '' path; do
  candidates+=("${path##*/}")
done < <(find "$DOWNLOADS_DIR" -mindepth 1 -maxdepth 1 \( -type f -o -type l \) -newercm "$marker" \
  ! -name '.*' ! -name '*.crdownload' ! -name '*.download' ! -name '*.part' ! -name '*.partial' \
  -print0)

# Wi-Fi の名前（SSID）で判定しない理由: 最近の macOS は位置情報の許可が無いと SSID を返さないため。
# 代わりに Tailscale が linux-pc と直接つながっている相手の IP がプライベートアドレスかで判定する。
is_on_lan() {
  local via
  via="$("$TAILSCALE" ping --timeout=2s -c 5 "$REMOTE_HOST" 2> /dev/null \
    | sed -n 's/.* via \([0-9.]*\):[0-9]*.*/\1/p' | tail -n 1)"
  case "$via" in
    10.* | 192.168.* | 172.1[6-9].* | 172.2[0-9].* | 172.3[01].*) return 0 ;;
    *) return 1 ;;
  esac
}

# symlink は heic-to-jpeg の変換結果を指すものだけたどる。どこでも指せる symlink をたどると、
# Downloads に置かれたリンク 1 つで秘密鍵などの手元のファイルまで送ってしまうため。
heic_cache_real="$(readlink -f "$HEIC_CACHE_DIR" 2> /dev/null || echo "$HEIC_CACHE_DIR")"

files=()
lan_checked=""
on_lan=1
for name in "${candidates[@]}"; do
  if [ -L "$DOWNLOADS_DIR/$name" ]; then
    target="$(readlink -f "$DOWNLOADS_DIR/$name")" || continue
    case "$target" in
      "$heic_cache_real"/*) ;;
      *)
        echo "heic-to-jpeg の置き場以外を指す symlink なので送らない: $name" >&2
        continue
        ;;
    esac
  fi
  size="$(wc -c < "$DOWNLOADS_DIR/$name" 2> /dev/null | tr -d ' ')" || continue
  [ -n "$size" ] || continue
  if [ "$size" -gt "$MAX_BYTES_OFF_LAN" ]; then
    # 大きいファイルがあるときだけ経路を調べる。tailscale ping は数秒かかることがあるため。
    if [ -z "$lan_checked" ]; then
      if is_on_lan; then on_lan=0; else on_lan=1; fi
      lan_checked=1
    fi
    if [ "$on_lan" -ne 0 ]; then
      echo "LAN の外なので送らない（$size バイト）: $name" >&2
      continue
    fi
  fi
  files+=("$name")
done

if [ "${#files[@]}" -gt 0 ]; then
  # ~/.ssh/config（1Password の鍵）を使わない理由: 接続のたびに Touch ID の承認が要り、無人で送れないため。
  # --copy-links: heic-to-jpeg が Downloads に作る symlink を、リンクではなく実体の JPEG として送るため。
  if (cd "$DOWNLOADS_DIR" && rsync --times --copy-links --timeout=60 \
      -e "ssh -F none -i $HOME/.ssh/id_ed25519 -o IdentityAgent=none -o BatchMode=yes -o ConnectTimeout=10" \
      -- "${files[@]}" "$REMOTE_TARGET"); then
    echo "送った: ${files[*]}"
  else
    echo "送れなかったので諦める: ${files[*]}" >&2
  fi
fi

mv "$next_marker" "$marker"
