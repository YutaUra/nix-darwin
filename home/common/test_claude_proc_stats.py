import unittest

import re

from claude_proc_stats import (
    CAPSULE_LEFT,
    CAPSULE_RIGHT,
    Usage,
    apply_usage,
    capsule,
    classify,
    collect,
    format_stats,
    parse_ps,
    summarize,
)

# 実機で観測したツリーの縮約: herdr → zsh → claude の配下に Bash ツール・MCP・statusLine 自身がいる。
PS_OUTPUT = """\
  100     1 /etc/profiles/per-user/u/bin/herdr server
  200   100 -zsh
  300   200 claude -c
  310   300 /nix/store/x-bash/bin/bash -c make
  311   310 cc foo.c
  320   300 npm exec figma-console-mcp@latest
  321   320 node /x/figma-console-mcp/index.js
  330   300 caffeinate -i
  340   300 /bin/sh -c claude-statusline
  341   340 /nix/store/x/bin/claude-statusline
  342   341 python3 claude-proc-stats
  400     1 /usr/bin/unrelated
"""


def visible_text(line):
    without_ansi = re.sub(r"\x1b\[[0-9;]*m", "", line)
    return re.sub(f"[{CAPSULE_LEFT}{CAPSULE_RIGHT}]", "|", without_ansi)


def pids(procs):
    return sorted(proc.pid for proc in procs)


class ParsePsTest(unittest.TestCase):
    def test_コマンドに空白を含む行も1プロセスとして読む(self):
        procs = parse_ps(PS_OUTPUT)

        self.assertEqual(procs[310].args, "/nix/store/x-bash/bin/bash -c make")
        self.assertEqual(procs[310].ppid, 300)

    def test_数値として読めない行は無視する(self):
        procs = parse_ps("garbage line\n  1  0 launchd\n")

        self.assertEqual(list(procs), [1])


class ClassifyTest(unittest.TestCase):
    def setUp(self):
        self.procs = parse_ps(PS_OUTPUT)

    def test_自分の祖先にいるclaudeを本体とする(self):
        groups = classify(self.procs, self_pid=342)

        self.assertEqual(pids(groups["claude"]), [300])

    def test_MCPサーバーは子孫も含めてmcpに入れる(self):
        groups = classify(self.procs, self_pid=342)

        self.assertEqual(pids(groups["mcp"]), [320, 321])

    def test_MCP以外の子孫はtoolsに入れる(self):
        groups = classify(self.procs, self_pid=342)

        self.assertEqual(pids(groups["tools"]), [310, 311, 330])

    def test_statusLine自身とその起動元は含めない(self):
        groups = classify(self.procs, self_pid=342)

        all_pids = pids(groups["claude"] + groups["tools"] + groups["mcp"])
        self.assertNotIn(340, all_pids)
        self.assertNotIn(342, all_pids)

    def test_node経由で起動されたclaudeも本体として見つける(self):
        procs = parse_ps("  300  1 node /nix/store/x-claude-code/bin/claude --resume\n  301  300 python3 x\n")

        self.assertEqual(pids(classify(procs, self_pid=301)["claude"]), [300])

    def test_祖先にclaudeがいなければNoneを返す(self):
        procs = parse_ps("  10  1 zsh\n  11  10 python3\n")

        self.assertIsNone(classify(procs, self_pid=11))


class ApplyUsageTest(unittest.TestCase):
    def test_前回からのCPU時間の増分を経過時間で割って使用率にする(self):
        procs = [parse_ps("  300  1 claude\n")[300]]

        apply_usage(procs, {300: Usage(cpu_seconds=12.0, mem_kb=1024)}, previous_cpu={300: 10.0}, elapsed_seconds=4.0)

        self.assertEqual(procs[0].cpu, 50.0)
        self.assertEqual(procs[0].mem_kb, 1024)

    def test_前回の記録がないプロセスは区間内に起動したとみなし全CPU時間を数える(self):
        procs = [parse_ps("  311  1 cc\n")[311]]

        apply_usage(procs, {311: Usage(cpu_seconds=1.0, mem_kb=0)}, previous_cpu={300: 10.0}, elapsed_seconds=2.0)

        self.assertEqual(procs[0].cpu, 50.0)

    def test_前回の記録そのものがなければCPUは不明とする(self):
        procs = [parse_ps("  300  1 claude\n")[300]]

        apply_usage(procs, {300: Usage(cpu_seconds=12.0, mem_kb=1024)}, previous_cpu=None, elapsed_seconds=None)

        self.assertIsNone(procs[0].cpu)
        self.assertEqual(procs[0].mem_kb, 1024)

    def test_計測できなかったプロセスはメモリ0とする(self):
        procs = [parse_ps("  300  1 claude\n")[300]]

        apply_usage(procs, {}, previous_cpu={}, elapsed_seconds=1.0)

        self.assertEqual(procs[0].mem_kb, 0)
        self.assertEqual(procs[0].cpu, 0.0)


class FormatStatsTest(unittest.TestCase):
    def _stats(self, cpu_known=True):
        procs = parse_ps(PS_OUTPUT)
        groups = classify(procs, self_pid=342)
        usage = {
            300: Usage(cpu_seconds=1.25, mem_kb=491520),
            310: Usage(cpu_seconds=3.0, mem_kb=102400),
            311: Usage(cpu_seconds=0.5, mem_kb=102400),
            330: Usage(cpu_seconds=0.0, mem_kb=1000),
            320: Usage(cpu_seconds=0.0, mem_kb=163840),
            321: Usage(cpu_seconds=0.05, mem_kb=163840),
        }
        previous = {pid: 0.0 for pid in usage} if cpu_known else None
        apply_usage(groups["claude"] + groups["tools"] + groups["mcp"], usage, previous, 10.0 if cpu_known else None)
        return summarize(groups)

    def test_本体_ツール_MCPを1つずつカプセルにして順に並べる(self):
        self.assertEqual(
            visible_text(format_stats(self._stats())),
            "| claude 12% 480M | | tools(3) 35% 201M | | mcp(2) 0% 320M |",
        )

    def test_CPUが不明なときはCPU欄を出さずメモリだけ表示する(self):
        self.assertEqual(
            visible_text(format_stats(self._stats(cpu_known=False))),
            "| claude 480M | | tools(3) 201M | | mcp(2) 320M |",
        )

    def test_1GiB以上はG表記にする(self):
        procs = parse_ps("  300  1 claude\n  301  300 python3\n")
        groups = classify(procs, self_pid=301)
        apply_usage(groups["claude"], {300: Usage(cpu_seconds=0.0, mem_kb=1572864)}, {300: 0.0}, 1.0)

        self.assertTrue(visible_text(format_stats(summarize(groups))).startswith("| claude 0% 1.5G |"))


class CapsuleTest(unittest.TestCase):
    def test_claude_powerlineのcapsuleと同じ構造で描く(self):
        self.assertEqual(
            capsule("abc", bg="#292e42", fg="#bb9af7"),
            "\x1b[38;2;41;46;66m" + CAPSULE_LEFT + "\x1b[0m"
            "\x1b[48;2;41;46;66m\x1b[38;2;187;154;247m abc \x1b[0m"
            "\x1b[38;2;41;46;66m" + CAPSULE_RIGHT + "\x1b[0m",
        )


class CollectTest(unittest.TestCase):
    def _sampler(self, pid):
        return Usage(cpu_seconds=1.0, mem_kb=1024)

    def test_成功したら要約行と今回のCPU時間を返す(self):
        result = collect(lambda: (0, PS_OUTPUT, ""), self._sampler, self_pid=342, previous=None, now=100.0)

        self.assertTrue(visible_text(result.line).startswith("| claude 1M |"))
        self.assertIsNone(result.error)
        self.assertEqual(result.claude_pid, 300)
        self.assertEqual(result.cpu_seconds[300], 1.0)

    def test_前回の記録があればCPU使用率を出す(self):
        previous = {"time": 98.0, "cpu": {"300": 0.0}}

        result = collect(lambda: (0, PS_OUTPUT, ""), self._sampler, self_pid=342, previous=previous, now=100.0)

        self.assertTrue(visible_text(result.line).startswith("| claude 50% 1M |"))

    def test_psが失敗したら終了コードとstderrを理由に含める(self):
        result = collect(lambda: (1, "", "ps: boom\n"), self._sampler, self_pid=342, previous=None, now=0.0)

        self.assertIsNone(result.line)
        self.assertIn("exit=1", result.error)
        self.assertIn("ps: boom", result.error)

    def test_claudeが見つからなければ祖先の一覧を理由に含める(self):
        ps_output = "  10   1 zsh\n  11  10 python3 x\n"

        result = collect(lambda: (0, ps_output, ""), self._sampler, self_pid=11, previous=None, now=0.0)

        self.assertIsNone(result.line)
        self.assertIn("claude not found", result.error)
        self.assertIn("python3 x", result.error)


if __name__ == "__main__":
    unittest.main()
