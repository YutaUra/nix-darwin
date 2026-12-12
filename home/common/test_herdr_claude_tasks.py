import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).with_name("herdr-plugins") / "claude-tasks"))

import claude_tasks  # noqa: E402

SESSION_ID = "8378a007-ff3c-4e40-8057-2200eaf08c9c"


def write_task(directory, task_id, subject, status="pending", active_form=None, blocked_by=None):
    directory.mkdir(parents=True, exist_ok=True)
    task = {
        "id": str(task_id),
        "subject": subject,
        "description": "",
        "status": status,
        "blocks": [],
        "blockedBy": blocked_by or [],
    }
    if active_form:
        task["activeForm"] = active_form
    (directory / f"{task_id}.json").write_text(json.dumps(task, ensure_ascii=False))


class TaskDirResolutionTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.tasks_root = Path(self.tmp.name) / "tasks"
        self.tasks_root.mkdir()

    def tearDown(self):
        self.tmp.cleanup()

    def test_セッションIDの先頭8文字のディレクトリを返す(self):
        (self.tasks_root / "session-8378a007").mkdir()

        resolved = claude_tasks.resolve_task_dir(self.tasks_root, SESSION_ID)

        self.assertEqual(resolved, self.tasks_root / "session-8378a007")

    def test_session_listがあれば転送先のディレクトリを返す(self):
        own = self.tasks_root / "session-8378a007"
        own.mkdir()
        (own / ".session-list").write_text("session-7335ff25")
        (self.tasks_root / "session-7335ff25").mkdir()

        resolved = claude_tasks.resolve_task_dir(self.tasks_root, SESSION_ID)

        self.assertEqual(resolved, self.tasks_root / "session-7335ff25")

    def test_session_listの転送が循環しても止まる(self):
        a = self.tasks_root / "session-8378a007"
        b = self.tasks_root / "session-7335ff25"
        a.mkdir()
        b.mkdir()
        (a / ".session-list").write_text("session-7335ff25")
        (b / ".session-list").write_text("session-8378a007")

        resolved = claude_tasks.resolve_task_dir(self.tasks_root, SESSION_ID)

        self.assertIn(resolved, (a, b))

    def test_タスクを持つ設定ディレクトリを選ぶ(self):
        default = Path(self.tmp.name) / ".claude"
        private = Path(self.tmp.name) / ".claude-private"
        (default / "tasks").mkdir(parents=True)
        (private / "tasks" / "session-8378a007").mkdir(parents=True)

        root = claude_tasks.find_tasks_root([default, private], SESSION_ID)

        self.assertEqual(root, private / "tasks")

    def test_どの設定ディレクトリにも無ければ先頭を返す(self):
        default = Path(self.tmp.name) / ".claude"
        private = Path(self.tmp.name) / ".claude-private"

        root = claude_tasks.find_tasks_root([default, private], SESSION_ID)

        self.assertEqual(root, default / "tasks")


class LoadTasksTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name) / "session-8378a007"

    def tearDown(self):
        self.tmp.cleanup()

    def test_ID順に数値として並べる(self):
        for task_id in (10, 2, 1):
            write_task(self.dir, task_id, f"task {task_id}")

        tasks = claude_tasks.load_tasks(self.dir)

        self.assertEqual([t["id"] for t in tasks], ["1", "2", "10"])

    def test_壊れたJSONは読み飛ばす(self):
        write_task(self.dir, 1, "ok")
        (self.dir / "2.json").write_text("{broken")

        tasks = claude_tasks.load_tasks(self.dir)

        self.assertEqual([t["id"] for t in tasks], ["1"])

    def test_deletedのタスクは除外する(self):
        write_task(self.dir, 1, "keep")
        write_task(self.dir, 2, "gone", status="deleted")

        tasks = claude_tasks.load_tasks(self.dir)

        self.assertEqual([t["id"] for t in tasks], ["1"])

    def test_ディレクトリが無ければ空(self):
        self.assertEqual(claude_tasks.load_tasks(self.dir), [])


class RenderTest(unittest.TestCase):
    def tasks(self):
        return [
            {"id": "1", "subject": "調査", "status": "completed", "blockedBy": []},
            {"id": "2", "subject": "実装", "status": "in_progress", "activeForm": "実装中", "blockedBy": []},
            {"id": "3", "subject": "検証", "status": "pending", "blockedBy": ["2"]},
            {"id": "4", "subject": "後片付け", "status": "pending", "blockedBy": ["1"]},
        ]

    def test_ヘッダーに完了数と総数を出す(self):
        lines = claude_tasks.render(self.tasks(), width=40, color=False)

        self.assertIn("1/4", lines[0])

    def test_作業中のタスクはactiveFormを出す(self):
        lines = claude_tasks.render(self.tasks(), width=40, color=False)

        self.assertTrue(any("▸" in line and "実装中" in line for line in lines))

    def test_完了したタスクにチェックを付ける(self):
        lines = claude_tasks.render(self.tasks(), width=40, color=False)

        self.assertTrue(any("✔" in line and "調査" in line for line in lines))

    def test_未完了のタスクに待たされている間だけ依存先を出す(self):
        lines = claude_tasks.render(self.tasks(), width=40, color=False)

        waiting = next(line for line in lines if "検証" in line)
        unblocked = next(line for line in lines if "後片付け" in line)
        self.assertIn("#2", waiting)
        self.assertNotIn("#1", unblocked)

    def test_全角文字を含む行も表示幅に収める(self):
        tasks = [{"id": "1", "subject": "とても長い日本語のタスク名がここに入ります", "status": "pending", "blockedBy": []}]

        lines = claude_tasks.render(tasks, width=20, color=False)

        self.assertTrue(all(claude_tasks.display_width(line) <= 20 for line in lines))

    def test_ヘッダー1行目にセッションのタイトルを出す(self):
        lines = claude_tasks.render(self.tasks(), width=40, color=False, title="tasklist 機能の調査")

        self.assertIn("tasklist 機能の調査", lines[0])
        self.assertIn("1/4", lines[0])

    def test_長いタイトルは完了数を残して切り詰める(self):
        title = "とても長いセッションのタイトルがここに入ってしまう場合"

        lines = claude_tasks.render(self.tasks(), width=30, color=False, title=title)

        self.assertTrue(lines[0].endswith("1/4"))
        self.assertLessEqual(claude_tasks.display_width(lines[0]), 30)

    def test_タイトルが無ければTasksと出す(self):
        lines = claude_tasks.render(self.tasks(), width=40, color=False)

        self.assertTrue(lines[0].startswith("Tasks"))

    def test_エージェント名と状態は3行目に出す(self):
        lines = claude_tasks.render(self.tasks(), width=40, color=False, title="x", agent="claude", status="working")

        self.assertIn("claude · working", lines[2])
        self.assertNotIn("claude", lines[0])

    def test_タスクが無いときは案内を出す(self):
        lines = claude_tasks.render([], width=40, color=False)

        self.assertTrue(any("タスクはまだありません" in line for line in lines))


class VisibleRangeTest(unittest.TestCase):
    def test_収まるなら全部表示する(self):
        self.assertEqual(claude_tasks.visible_range(total=5, capacity=10, focus=4), (0, 5))

    def test_収まらないときは作業中のタスクが見える範囲にする(self):
        start, end = claude_tasks.visible_range(total=30, capacity=10, focus=25)

        self.assertEqual(end - start, 10)
        self.assertTrue(start <= 25 < end)

    def test_作業中が無ければ先頭から表示する(self):
        self.assertEqual(claude_tasks.visible_range(total=30, capacity=10, focus=None), (0, 10))


class ShrinkAmountTest(unittest.TestCase):
    def layout(self, split_x=0, split_width=172, pane_width=86):
        return {
            "panes": [
                {"pane_id": "w1:pA", "rect": {"x": split_x, "y": 0, "width": split_width - pane_width, "height": 50}},
                {"pane_id": "w1:pT", "rect": {"x": split_x + split_width - pane_width, "y": 0, "width": pane_width, "height": 50}},
            ],
            "splits": [
                {"direction": "right", "ratio": 0.5, "rect": {"x": split_x, "y": 0, "width": split_width, "height": 50}},
            ],
        }

    def test_目標の幅まで縮める比率を返す(self):
        amount = claude_tasks.shrink_amount(self.layout(), "w1:pT", target_width=43)

        self.assertAlmostEqual(amount, (86 - 43) / 172)

    def test_既に目標より狭ければNone(self):
        self.assertIsNone(claude_tasks.shrink_amount(self.layout(pane_width=40), "w1:pT", target_width=48))

    def test_入れ子のsplitでは直接の親splitの幅を基準にする(self):
        layout = self.layout(split_x=100, split_width=100, pane_width=50)
        layout["splits"].insert(0, {"direction": "right", "ratio": 0.5, "rect": {"x": 0, "y": 0, "width": 200, "height": 50}})

        amount = claude_tasks.shrink_amount(layout, "w1:pT", target_width=30)

        self.assertAlmostEqual(amount, (50 - 30) / 100)

    def test_ペインが見つからなければNone(self):
        self.assertIsNone(claude_tasks.shrink_amount(self.layout(), "w1:pX", target_width=40))


class PickTargetTest(unittest.TestCase):
    def panes(self):
        return [
            {"pane_id": "w1:p1", "tab_id": "w1:t1", "agent": "claude"},
            {"pane_id": "w1:p2", "tab_id": "w1:t1"},
            {"pane_id": "w1:p3", "tab_id": "w1:t2"},
        ]

    def test_起点のペインがエージェントならそのペインを選ぶ(self):
        self.assertEqual(claude_tasks.pick_target(self.panes(), "w1:p1"), "w1:p1")

    def test_起点がエージェントでなければ同じタブのエージェントを選ぶ(self):
        self.assertEqual(claude_tasks.pick_target(self.panes(), "w1:p2"), "w1:p1")

    def test_同じタブにエージェントが居なければNone(self):
        self.assertIsNone(claude_tasks.pick_target(self.panes(), "w1:p3"))


class AutoOpenTargetTest(unittest.TestCase):
    def panes(self, with_tasks_pane=False):
        panes = [{"pane_id": "w1:p1", "tab_id": "w1:t1", "agent": "claude"}]
        if with_tasks_pane:
            panes.append({"pane_id": "w1:p2", "tab_id": "w1:t1", "label": "Tasks"})
        return panes

    def event(self, agent="claude", released=False, pane_id="w1:p1"):
        return {"event": "pane.agent_detected",
                "data": {"pane_id": pane_id, "workspace_id": "w1", "agent": agent, "released": released}}

    def test_claudeが検出されたらそのペインを対象にする(self):
        self.assertEqual(claude_tasks.auto_open_target(self.event(), self.panes()), "w1:p1")

    def test_claude以外のエージェントでは開かない(self):
        self.assertIsNone(claude_tasks.auto_open_target(self.event(agent="codex"), self.panes()))

    def test_エージェントが終了したときは開かない(self):
        self.assertIsNone(claude_tasks.auto_open_target(self.event(released=True), self.panes()))

    def test_同じタブにTasksペインがあれば開かない(self):
        self.assertIsNone(claude_tasks.auto_open_target(self.event(), self.panes(with_tasks_pane=True)))

    def test_ペインが見つからなければ開かない(self):
        self.assertIsNone(claude_tasks.auto_open_target(self.event(pane_id="w1:p9"), self.panes()))


class AutoCloseTargetTest(unittest.TestCase):
    def panes(self, other_agent=False):
        panes = [
            # 終了直後の Claude ペインは agent が外れてシェルに戻っている。
            {"pane_id": "w1:p1", "tab_id": "w1:t1"},
            {"pane_id": "w1:p2", "tab_id": "w1:t1", "label": "Tasks"},
            {"pane_id": "w1:p3", "tab_id": "w1:t2", "label": "Tasks"},
        ]
        if other_agent:
            panes.append({"pane_id": "w1:p4", "tab_id": "w1:t1", "agent": "claude"})
        return panes

    def event(self, released=True, pane_id="w1:p1", agent=None):
        data = {"pane_id": pane_id, "workspace_id": "w1", "released": released}
        if agent:
            data["agent"] = agent
        return {"event": "pane.agent_detected", "data": data}

    def test_エージェントが終了したら同じタブのTasksペインを閉じる(self):
        self.assertEqual(claude_tasks.auto_close_target(self.event(), self.panes()), "w1:p2")

    def test_エージェントが検出されただけなら閉じない(self):
        self.assertIsNone(claude_tasks.auto_close_target(self.event(released=False, agent="claude"), self.panes()))

    def test_同じタブに別のエージェントが残っていれば閉じない(self):
        self.assertIsNone(claude_tasks.auto_close_target(self.event(), self.panes(other_agent=True)))

    def test_Tasksペインが無ければNone(self):
        panes = [{"pane_id": "w1:p1", "tab_id": "w1:t1"}]

        self.assertIsNone(claude_tasks.auto_close_target(self.event(), panes))

    def test_ペインが見つからなければ閉じない(self):
        self.assertIsNone(claude_tasks.auto_close_target(self.event(pane_id="w1:p9"), self.panes()))


class FindExistingPaneTest(unittest.TestCase):
    def test_同じタブのTasksペインを見つける(self):
        panes = [
            {"pane_id": "w1:p9", "tab_id": "w1:t2", "label": "Tasks"},
            {"pane_id": "w1:p8", "tab_id": "w1:t1", "label": "Tasks"},
        ]

        self.assertEqual(claude_tasks.find_existing_pane(panes, "w1:t1"), "w1:p8")

    def test_無ければNone(self):
        panes = [{"pane_id": "w1:p1", "tab_id": "w1:t1", "label": "hunk"}]

        self.assertIsNone(claude_tasks.find_existing_pane(panes, "w1:t1"))


if __name__ == "__main__":
    unittest.main()
