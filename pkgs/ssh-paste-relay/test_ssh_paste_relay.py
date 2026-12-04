"""ssh-paste-relay の単体テスト。実行: python3 -m unittest pkgs/ssh-paste-relay/test_ssh_paste_relay.py"""
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(__file__))
import ssh_paste_relay as relay  # noqa: E402

START, END = relay.PASTE_START, relay.PASTE_END


class FakeUploader:
    def __init__(self, fail=False):
        self.calls = []
        self.fail = fail

    def __call__(self, local):
        self.calls.append(local)
        if self.fail:
            raise RuntimeError("upload failed")
        return "/home/u/.cache/ssh-paste/x/" + os.path.basename(local)


class RewriteTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.img = os.path.join(self.dir, "スクリーンショット 2026-12-04 21.48.44.png")
        with open(self.img, "wb") as f:
            f.write(b"png")
        self.escaped = self.img.replace(" ", "\\ ")

    def test_DnDのエスケープされたパスを転送先のパスに置き換える(self):
        up = FakeUploader()
        out = relay.rewrite(self.escaped, up, max_bytes=100)
        self.assertEqual(out, "/home/u/.cache/ssh-paste/x/スクリーンショット\\ 2026-12-04\\ 21.48.44.png")
        self.assertEqual(up.calls, [self.img])

    def test_文章の中のパスだけを置き換え前後の文章は残す(self):
        out = relay.rewrite("この画像を見て " + self.escaped + " どう？", FakeUploader(), max_bytes=100)
        self.assertEqual(out, "この画像を見て /home/u/.cache/ssh-paste/x/スクリーンショット\\ 2026-12-04\\ 21.48.44.png どう？")

    def test_引用符で囲まれたパスは引用符を保って置き換える(self):
        out = relay.rewrite("'" + self.img + "'", FakeUploader(), max_bytes=100)
        self.assertEqual(out, "'/home/u/.cache/ssh-paste/x/スクリーンショット 2026-12-04 21.48.44.png'")

    def test_複数のパスをそれぞれ置き換える(self):
        other = os.path.join(self.dir, "b.txt")
        open(other, "w").close()
        up = FakeUploader()
        out = relay.rewrite(self.escaped + " " + other, up, max_bytes=100)
        self.assertEqual(len(up.calls), 2)
        self.assertTrue(out.endswith(" /home/u/.cache/ssh-paste/x/b.txt"))

    def test_手元に無いパスやディレクトリは書き換えない(self):
        up = FakeUploader()
        text = "/no/such/file.png と " + self.dir
        self.assertEqual(relay.rewrite(text, up, max_bytes=100), text)
        self.assertEqual(up.calls, [])

    def test_上限を超える大きさのファイルは書き換えない(self):
        up = FakeUploader()
        self.assertEqual(relay.rewrite(self.escaped, up, max_bytes=2), self.escaped)
        self.assertEqual(up.calls, [])

    def test_転送に失敗したら元のパスのまま残す(self):
        self.assertEqual(relay.rewrite(self.escaped, FakeUploader(fail=True), max_bytes=100), self.escaped)

    def test_隠しディレクトリの中のファイルは転送しない(self):
        secret_dir = os.path.join(self.dir, ".ssh")
        os.mkdir(secret_dir)
        key = os.path.join(secret_dir, "id_ed25519")
        open(key, "w").close()
        up = FakeUploader()
        text = "cat " + key
        self.assertEqual(relay.rewrite(text, up, max_bytes=100), text)
        self.assertEqual(up.calls, [])

    def test_隠しファイルは転送しない(self):
        env = os.path.join(self.dir, ".env")
        open(env, "w").close()
        up = FakeUploader()
        self.assertEqual(relay.rewrite(env, up, max_bytes=100), env)
        self.assertEqual(up.calls, [])

    def test_シンボリックリンクは実体の場所で判定する(self):
        secret_dir = os.path.join(self.dir, ".aws")
        os.mkdir(secret_dir)
        cred = os.path.join(secret_dir, "credentials")
        open(cred, "w").close()
        link = os.path.join(self.dir, "innocent.png")
        os.symlink(cred, link)
        up = FakeUploader()
        self.assertEqual(relay.rewrite(link, up, max_bytes=100), link)
        self.assertEqual(up.calls, [])

    def _denied_tree(self):
        denied = os.path.join(self.dir, "Library")
        os.makedirs(os.path.join(denied, "Keychains"))
        target = os.path.join(denied, "Keychains", "login.keychain-db")
        open(target, "w").close()
        return denied, target

    def test_拒否するディレクトリの中のファイルは転送しない(self):
        denied, target = self._denied_tree()
        self.assertFalse(relay.is_allowed(target, denied_dirs=[denied]))
        self.assertTrue(relay.is_allowed(self.img, denied_dirs=[denied]))

    def test_大文字小文字を変えても拒否するディレクトリの判定をすり抜けない(self):
        # macOS のファイルシステムは大文字小文字を区別しないので、library/keychains も同じ場所を指す
        denied, target = self._denied_tree()
        variant = target.replace("Library", "library").replace("Keychains", "KEYCHAINS")
        if not os.path.exists(variant):
            self.skipTest("大文字小文字を区別するファイルシステム")
        self.assertFalse(relay.is_allowed(variant, denied_dirs=[denied]))

    def test_データボリューム経由のパスでも拒否するディレクトリの判定をすり抜けない(self):
        # macOS では /System/Volumes/Data/<パス> も同じファイルを指す（firmlink）
        denied, target = self._denied_tree()
        variant = "/System/Volumes/Data" + os.path.realpath(target)
        if not os.path.exists(variant):
            self.skipTest("firmlink の無い環境")
        self.assertFalse(relay.is_allowed(variant, denied_dirs=[denied]))

class UploadCommandTest(unittest.TestCase):
    def test_転送先は自分だけが読める権限で作る(self):
        cmd = relay.upload_command(".cache/ssh-paste/abc/a.png")
        self.assertTrue(cmd.startswith("umask 077 && "))


class PasteFilterTest(unittest.TestCase):
    def make(self):
        return relay.PasteFilter(lambda text: text.replace("/mac/a.png", "/pc/a.png"))

    def test_bracketed_paste_の中身だけを書き換える(self):
        f = self.make()
        out = f.feed(b"ls " + START + b"/mac/a.png" + END + b"\r")
        self.assertEqual(out, b"ls " + START + b"/pc/a.png" + END + b"\r")

    def test_目印が複数の読み込みにまたがっても書き換える(self):
        f = self.make()
        out = f.feed(START[:3]) + f.feed(START[3:] + b"/mac/") + f.feed(b"a.png" + END[:2]) + f.feed(END[2:])
        self.assertEqual(out, START + b"/pc/a.png" + END)

    def test_手入力は書き換えずにすぐ送る(self):
        self.assertEqual(self.make().feed(b"/mac/a.png"), b"/mac/a.png")

    def test_矢印キーは貯めずにすぐ送る(self):
        self.assertEqual(self.make().feed(b"\x1b[A"), b"\x1b[A")

    def test_目印の書き出しと同じ入力は貯め_flushで送る(self):
        f = self.make()
        self.assertEqual(f.feed(b"\x1b"), b"")
        self.assertTrue(f.pending())
        self.assertEqual(f.flush(), b"\x1b")
        self.assertFalse(f.pending())


if __name__ == "__main__":
    unittest.main()
