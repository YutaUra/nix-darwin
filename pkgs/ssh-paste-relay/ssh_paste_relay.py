#!/usr/bin/env python3
"""ssh-paste-relay: ssh を疑似端末で包み、貼り付け（bracketed paste）に含まれる手元のファイルの
パスを、接続先へ転送したファイルのパスに置き換えてから送る。

Mac の画像を DnD / Cmd+V したとき、接続先（linux-pc）の Claude Code などがそのファイルを
読めるようにするため。手入力は bracketed paste で囲まれないので書き換えない。

使い方: ssh-paste-relay [ssh のオプション...] <host> [-- <リモートコマンド...>]
"""
import fcntl
import hashlib
import os
import pty
import re
import select
import shlex
import signal
import subprocess
import sys
import termios
import tty

PASTE_START = b"\x1b[200~"
PASTE_END = b"\x1b[201~"
MAX_BYTES = 50 * 1024 * 1024
REMOTE_DIR = ".cache/ssh-paste"
# 開始の目印の書き出しだけが届いたとき、続きを待つ時間。Esc キー単体の入力を止めないよう短くする。
PENDING_TIMEOUT = 0.05

# 引用符で囲まれた絶対パス、またはエスケープされた空白を含む絶対パス（Ghostty の DnD の形）
PATH_RE = re.compile(r"""'(/[^']+)'|"(/[^"]+)"|((?:~|/)(?:\\.|[^\s\\'"])+)""")


# 貼り付けた文章に秘密情報のパスが含まれていても（cat ~/.ssh/id_ed25519 をコピーした等）、
# 気づかないうちに接続先へコピーしないため、隠しファイル・隠しディレクトリの中と ~/Library は転送しない。
# ~/Library 全体にする理由: キーチェーン・Cookie・メール・各アプリのデータなど秘密情報が多いため。
# 拡張子で画像に絞らない理由: 画像以外のファイル（PDF やログ）を渡したい場面もあるため。
_DENIED_DIRS = [os.path.expanduser("~/Library")]


def _is_within(path, directory):
    # パスの文字列ではなくファイルシステム上の実体（st_dev, st_ino）で比べる理由: macOS では大文字小文字の違い・
    # NFD のファイル名・/System/Volumes/Data 経由（firmlink）でも同じ場所を指せ、文字列比較ではすり抜けられるため。
    try:
        target = os.stat(directory)
    except OSError:
        return False
    p = path
    while True:
        try:
            st = os.stat(p)
            if (st.st_dev, st.st_ino) == (target.st_dev, target.st_ino):
                return True
        except OSError:
            pass
        parent = os.path.dirname(p)
        if parent == p:
            return False
        p = parent


def is_allowed(path, denied_dirs=None):
    real = os.path.realpath(path)
    if any(part.startswith(".") for part in real.split(os.sep) if part not in ("", ".", "..")):
        return False
    return not any(_is_within(real, d) for d in (_DENIED_DIRS if denied_dirs is None else denied_dirs))


def upload_command(rel):
    """接続先で rel（ホームからの相対パス）にファイルを書き込むコマンド。自分だけが読める権限で作る。"""
    return (
        "umask 077 && mkdir -p " + shlex.quote(os.path.dirname(rel)) + " && cat > " + shlex.quote(rel)
    )


def _escape(path):
    return re.sub(r"([\s'\"\\])", r"\\\1", path)


def rewrite(text, upload, max_bytes=MAX_BYTES, log=None):
    """text の中の、手元に実在するファイルのパスを upload(local) が返すパスに置き換える。"""

    def repl(m):
        single, double, bare = m.group(1), m.group(2), m.group(3)
        local = single or double or re.sub(r"\\(.)", r"\1", bare)
        local = os.path.expanduser(local)
        if (
            not os.path.isfile(local)
            or not is_allowed(local)
            or os.path.getsize(local) > max_bytes
        ):
            return m.group(0)
        try:
            remote = upload(local)
        except Exception as e:  # 転送できなければ元のパスのまま送る（入力そのものは失わない）
            if log:
                print(f"upload failed {local}: {e}", file=log, flush=True)
            return m.group(0)
        if single:
            return "'" + remote + "'"
        if double:
            return '"' + remote + '"'
        return _escape(remote)

    return PATH_RE.sub(repl, text)


class PasteFilter:
    """キー入力の中から bracketed paste を見つけ、中身だけを rewrite_text で書き換える。"""

    def __init__(self, rewrite_text):
        self.rewrite_text = rewrite_text
        self.buf = b""
        self.in_paste = False

    def feed(self, data):
        self.buf += data
        out = b""
        while self.buf:
            if not self.in_paste:
                i = self.buf.find(PASTE_START)
                if i < 0:
                    hold = self._partial_start_len()
                    out += self.buf[: len(self.buf) - hold]
                    self.buf = self.buf[len(self.buf) - hold:]
                    break
                out += self.buf[:i]
                self.buf = self.buf[i + len(PASTE_START):]
                self.in_paste = True
            else:
                j = self.buf.find(PASTE_END)
                if j < 0:
                    break
                text = self.buf[:j].decode("utf-8", "surrogateescape")
                new = self.rewrite_text(text).encode("utf-8", "surrogateescape")
                out += PASTE_START + new + PASTE_END
                self.buf = self.buf[j + len(PASTE_END):]
                self.in_paste = False
        return out

    def _partial_start_len(self):
        for n in range(min(len(self.buf), len(PASTE_START) - 1), 0, -1):
            if PASTE_START.startswith(self.buf[-n:]):
                return n
        return 0

    def pending(self):
        """開始の目印の書き出しだけを貯めているか（貼り付けの途中は含まない）。"""
        return bool(self.buf) and not self.in_paste

    def flush(self):
        out, self.buf = self.buf, b""
        return out


class Uploader:
    """ControlMaster で 1 本の接続を使い回し、ファイルを接続先の ~/.cache/ssh-paste に送る。"""

    def __init__(self, transfer_args, base_opts, log):
        self.transfer_args = transfer_args
        self.base_opts = base_opts
        self.log = log
        self.remote_home = None

    def _ssh(self, remote_command, data=None):
        return subprocess.run(
            ["ssh", *self.base_opts, *self.transfer_args, remote_command],
            input=data, capture_output=True, check=True,
        ).stdout

    def __call__(self, local):
        if self.remote_home is None:
            self.remote_home = self._ssh('printf %s "$HOME"').decode()
        with open(local, "rb") as f:
            data = f.read()
        # 内容のハッシュで分ける理由: 同じ名前の別の画像（スクショは名前が日時だけ）を上書きしないため。
        rel = f"{REMOTE_DIR}/{hashlib.sha256(data).hexdigest()[:16]}/{os.path.basename(local)}"
        self._ssh(upload_command(rel), data)
        remote = self.remote_home + "/" + rel
        print(f"uploaded {local} -> {remote}", file=self.log, flush=True)
        return remote


def parse_args(argv):
    if "--" in argv:
        i = argv.index("--")
        return argv[:i], argv[i + 1:]
    return argv, []


def main(argv):
    conn_args, command = parse_args(argv)
    # TMPDIR（macOS は /var/folders/...）の下だと Unix ソケットのパスの上限 104 バイトを超えるため ~/.ssh に置く
    base_opts = [
        "-o", "ControlMaster=auto",
        "-o", "ControlPath=" + os.path.expanduser("~/.ssh/ssh-paste-%C"),
        "-o", "ControlPersist=120",
    ]
    log = open(os.environ.get("SSH_PASTE_RELAY_LOG", os.devnull), "a")
    uploader = Uploader([a for a in conn_args if a != "-t"], base_opts, log)
    paste_filter = PasteFilter(lambda text: rewrite(text, uploader, log=log))

    pid, fd = pty.fork()
    if pid == 0:
        os.execvp("ssh", ["ssh", *base_opts, *conn_args, *command])

    stdin_is_tty = os.isatty(0)
    old = termios.tcgetattr(0) if stdin_is_tty else None

    def resize(*_):
        if stdin_is_tty:
            fcntl.ioctl(fd, termios.TIOCSWINSZ, fcntl.ioctl(0, termios.TIOCGWINSZ, b"\0" * 8))

    signal.signal(signal.SIGWINCH, resize)
    resize()
    if stdin_is_tty:
        tty.setraw(0)
    try:
        while True:
            timeout = PENDING_TIMEOUT if paste_filter.pending() else None
            r, _, _ = select.select([0, fd], [], [], timeout)
            if not r:
                os.write(fd, paste_filter.flush())
                continue
            if fd in r:
                try:
                    data = os.read(fd, 65536)
                except OSError:
                    break
                if not data:
                    break
                os.write(1, data)
            if 0 in r:
                data = os.read(0, 65536)
                if not data:
                    break
                out = paste_filter.feed(data)
                if out:
                    os.write(fd, out)
    finally:
        if old is not None:
            termios.tcsetattr(0, termios.TCSADRAIN, old)
    _, status = os.waitpid(pid, 0)
    return os.waitstatus_to_exitcode(status)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
