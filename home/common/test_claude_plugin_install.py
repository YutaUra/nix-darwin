import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name("claude-plugin-install.sh")

# 実際の claude の代わりに、受け取った引数と CLAUDE_CONFIG_DIR を記録するだけのスタブ。
FAKE_CLAUDE = """#!/usr/bin/env bash
printf '%s|%s\\n' "${CLAUDE_CONFIG_DIR-<unset>}" "$*" >> "$FAKE_CLAUDE_LOG"
if [ -n "${FAKE_SETTINGS-}" ]; then
  if [ -L "$FAKE_SETTINGS" ]; then
    echo "settings:symlink" >> "$FAKE_CLAUDE_LOG"
  elif [ -w "$FAKE_SETTINGS" ]; then
    echo "settings:writable" >> "$FAKE_CLAUDE_LOG"
  fi
fi
case " $* " in
  *" $FAKE_CLAUDE_FAIL_ID "*) exit 1 ;;
esac
exit 0
"""


class ClaudePluginInstallTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name) / "home"
        self.home.mkdir()
        bin_dir = Path(self.tmp.name) / "bin"
        bin_dir.mkdir()
        fake = bin_dir / "claude"
        fake.write_text(FAKE_CLAUDE)
        fake.chmod(0o755)
        self.log = Path(self.tmp.name) / "claude.log"
        self.env = {
            **os.environ,
            "HOME": str(self.home),
            "PATH": f"{bin_dir}:{os.environ['PATH']}",
            "FAKE_CLAUDE_LOG": str(self.log),
            "FAKE_CLAUDE_FAIL_ID": "",
            "FAKE_SETTINGS": "",
        }
        self.env.pop("CLAUDE_CONFIG_DIR", None)

    def tearDown(self):
        self.tmp.cleanup()

    def make_config_dir(self, name, installed=None, marketplaces=("m",)):
        config_dir = self.home / name
        (config_dir / "plugins").mkdir(parents=True)
        (config_dir / "plugins" / "known_marketplaces.json").write_text(
            json.dumps({name: {"source": {}} for name in marketplaces})
        )
        if installed is not None:
            plugins = {plugin_id: [{"scope": "user"}] for plugin_id in installed}
            (config_dir / "plugins" / "installed_plugins.json").write_text(
                json.dumps({"version": 2, "plugins": plugins})
            )
        return config_dir

    def link_readonly_settings(self, config_dir):
        store = Path(self.tmp.name) / "store"
        store.mkdir()
        target = store / "settings.json"
        target.write_text('{"enabledPlugins": {}}')
        target.chmod(0o444)
        settings = config_dir / "settings.json"
        settings.symlink_to(target)
        self.env["FAKE_SETTINGS"] = str(settings)
        return settings, target

    def run_script(self, config_dir, *plugin_ids):
        return subprocess.run(
            # writeShellApplication と同じ strict mode で動かす。
            ["bash", "-euo", "pipefail", str(SCRIPT), str(config_dir), *plugin_ids],
            env=self.env,
            capture_output=True,
            text=True,
        )

    def calls(self):
        if not self.log.exists():
            return []
        return self.log.read_text().splitlines()

    def test_未インストールのpluginだけをinstallする(self):
        config_dir = self.make_config_dir(".claude", installed=["a@m"])

        result = self.run_script(config_dir, "a@m", "b@m")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls(), ["<unset>|plugin install b@m"])

    def test_installed_plugins_jsonが無ければ全てinstallする(self):
        config_dir = self.make_config_dir(".claude")

        self.run_script(config_dir, "a@m")

        self.assertEqual(self.calls(), ["<unset>|plugin install a@m"])

    def test_pluginsディレクトリが無い設定ディレクトリでは何もしない(self):
        config_dir = self.home / ".claude-private"
        config_dir.mkdir()

        result = self.run_script(config_dir, "a@m")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls(), [])

    def test_既定以外の設定ディレクトリではCLAUDE_CONFIG_DIRを渡す(self):
        config_dir = self.make_config_dir(".claude-private", installed=[])

        self.run_script(config_dir, "a@m")

        self.assertEqual(self.calls(), [f"{config_dir}|plugin install a@m"])

    def test_既定の設定ディレクトリでは継承したCLAUDE_CONFIG_DIRを外す(self):
        config_dir = self.make_config_dir(".claude", installed=[])
        self.env["CLAUDE_CONFIG_DIR"] = str(self.home / ".claude-private")

        self.run_script(config_dir, "a@m")

        self.assertEqual(self.calls(), ["<unset>|plugin install a@m"])

    def test_install失敗時は警告して残りを続け終了コードは0(self):
        config_dir = self.make_config_dir(".claude", installed=[])
        self.env["FAKE_CLAUDE_FAIL_ID"] = "a@m"

        result = self.run_script(config_dir, "a@m", "b@m")

        self.assertEqual(result.returncode, 0)
        self.assertIn("a@m", result.stderr)
        self.assertEqual(
            self.calls(),
            ["<unset>|plugin install a@m", "<unset>|plugin install b@m"],
        )

    def test_marketplaceが未登録のpluginはinstallしない(self):
        config_dir = self.make_config_dir(".claude", installed=[], marketplaces=["m"])

        result = self.run_script(config_dir, "a@unknown", "b@m")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls(), ["<unset>|plugin install b@m"])

    def test_install中はsettings_jsonを書き込める実ファイルにし終わったらsymlinkに戻す(self):
        config_dir = self.make_config_dir(".claude", installed=[])
        settings, target = self.link_readonly_settings(config_dir)

        result = self.run_script(config_dir, "a@m")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls(), ["<unset>|plugin install a@m", "settings:writable"])
        self.assertTrue(settings.is_symlink())
        self.assertEqual(os.readlink(settings), str(target))

    def test_install失敗時もsettings_jsonをsymlinkに戻す(self):
        config_dir = self.make_config_dir(".claude", installed=[])
        settings, target = self.link_readonly_settings(config_dir)
        self.env["FAKE_CLAUDE_FAIL_ID"] = "a@m"

        self.run_script(config_dir, "a@m")

        self.assertTrue(settings.is_symlink())
        self.assertEqual(os.readlink(settings), str(target))

    def test_install不要ならsettings_jsonに触らない(self):
        config_dir = self.make_config_dir(".claude", installed=["a@m"])
        settings, target = self.link_readonly_settings(config_dir)
        before = os.lstat(settings).st_ino

        self.run_script(config_dir, "a@m")

        self.assertEqual(os.lstat(settings).st_ino, before)
        self.assertEqual(self.calls(), [])


if __name__ == "__main__":
    unittest.main()
