#!/usr/bin/env python3
"""Claude Code のタスク一覧 (TaskCreate / TaskUpdate) を herdr の split pane に表示する。

  claude_tasks.py toggle   同じタブの Tasks ペインを開く / 閉じる（キーバインド用 action）
  claude_tasks.py pane     Tasks ペイン本体。対象ペインのタスクを読み続けて描画する
  claude_tasks.py auto-open pane.agent_detected イベントで Claude の横に Tasks を開く
  claude_tasks.py auto-close pane.agent_detected (released) イベントで Tasks を閉じる
"""
from __future__ import annotations

import json
import os
import select
import shutil
import subprocess
import sys
import time
import unicodedata
from pathlib import Path
from typing import Any, Iterable, Optional

PLUGIN_ID = "yutaura.claude-tasks"
PANE_ENTRYPOINT = "tasks"
# herdr は manifest の [[panes]].title をペインの label にする。toggle はこの label で
# 既存ペインを探すため、herdr-plugin.toml の title と揃えておくこと。
PANE_LABEL = "Tasks"
TARGET_ENV = "CLAUDE_TASKS_TARGET"
POLL_SECONDS = 1.0
SESSION_DIR_PREFIX_LEN = 8
MAX_SESSION_LIST_HOPS = 8
HEADER_LINES = 3
# 40 列前後あれば日本語のタスク名もおおむね読め、エージェント側の幅を圧迫しすぎない。
PANE_TARGET_WIDTH = 48

MARKS = {"completed": "✔", "in_progress": "▸", "pending": "○"}

ANSI_RESET = "\x1b[0m"
ANSI_DIM = "\x1b[2m"
ANSI_BOLD_CYAN = "\x1b[1;36m"
ANSI_YELLOW = "\x1b[33m"


# 会話ログ (jsonl) の TaskCreate / TaskUpdate を再生しない理由: 採番や deleted の扱いの再現が要る。
# tasks/ の JSON は Claude Code が書く最新状態だが非公開仕様なので、形が変わったらここを直す。


def resolve_task_dir(tasks_root: Path, session_id: str) -> Path:
    """セッションのタスク置き場を返す。

    resume / clear で会話の ID とタスク一覧の ID がずれると、Claude Code は
    session-<id 先頭8文字>/.session-list に本来の一覧のディレクトリ名を書いて転送する。
    """
    current = tasks_root / f"session-{session_id[:SESSION_DIR_PREFIX_LEN]}"
    seen = set()
    for _ in range(MAX_SESSION_LIST_HOPS):
        if current in seen:
            break
        seen.add(current)
        forward = _read_session_list(current)
        if not forward:
            break
        current = tasks_root / forward
    return current


def _read_session_list(directory: Path) -> Optional[str]:
    try:
        text = (directory / ".session-list").read_text()
    except OSError:
        return None
    for line in text.splitlines():
        name = line.strip()
        # 区切り文字を含む値はディレクトリ名として扱わない（tasks/ の外を読まないため）。
        if name and "/" not in name and name not in (".", ".."):
            return name
    return None


def find_tasks_root(config_dirs: Iterable[Path], session_id: str) -> Path:
    candidates = [Path(d) / "tasks" for d in config_dirs]
    session_dir = f"session-{session_id[:SESSION_DIR_PREFIX_LEN]}"
    for root in candidates:
        if (root / session_dir).is_dir():
            return root
    return candidates[0]


def claude_config_dirs() -> list:
    home = Path.home()
    dirs = []
    env_dir = os.environ.get("CLAUDE_CONFIG_DIR")
    if env_dir:
        dirs.append(Path(env_dir))
    # private プロファイルは ~/.claude-private も使うため、両方を探す。
    for d in (home / ".claude", home / ".claude-private"):
        if d not in dirs:
            dirs.append(d)
    return dirs


def load_tasks(directory: Path) -> list:
    tasks = []
    try:
        entries = list(directory.glob("*.json"))
    except OSError:
        return []
    for entry in entries:
        try:
            task = json.loads(entry.read_text())
        except (OSError, ValueError):
            # 書き込み途中のファイルを読むこともあるので、次の描画で拾い直す。
            continue
        if not isinstance(task, dict) or task.get("status") == "deleted":
            continue
        tasks.append(task)
    tasks.sort(key=_task_sort_key)
    return tasks


def _task_sort_key(task: dict) -> tuple:
    task_id = str(task.get("id", ""))
    return (0, int(task_id), "") if task_id.isdigit() else (1, 0, task_id)



def display_width(text: str) -> int:
    width = 0
    for ch in text:
        if unicodedata.combining(ch):
            continue
        width += 2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1
    return width


def truncate(text: str, width: int) -> str:
    if display_width(text) <= width:
        return text
    if width <= 0:
        return ""
    out = ""
    for ch in text:
        if display_width(out + ch) > width - 1:
            break
        out += ch
    return out + "…"


def visible_range(total: int, capacity: int, focus: Optional[int]) -> tuple:
    if total <= capacity:
        return (0, total)
    if focus is None:
        return (0, capacity)
    # 作業中のタスクの前に完了済みを少し残し、直前の流れも見えるようにする。
    start = max(0, min(focus - capacity // 3, total - capacity))
    return (start, start + capacity)


def render(tasks: list, width: int, height: Optional[int] = None, color: bool = True,
           agent: Optional[str] = None, status: Optional[str] = None,
           title: Optional[str] = None) -> list:
    def paint(text: str, style: str) -> str:
        return f"{style}{text}{ANSI_RESET}" if color and style else text

    done = sum(1 for t in tasks if t.get("status") == "completed")
    counter = f"{done}/{len(tasks)}"
    heading = truncate(title or "Tasks", max(0, width - display_width(counter) - 1))
    gap = max(1, width - display_width(heading) - display_width(counter))
    header = truncate(heading + " " * gap + counter, width)
    label = " · ".join(x for x in (agent, status) if x)

    bar_width = max(0, width)
    filled = round(bar_width * done / len(tasks)) if tasks else 0
    bar = paint("━" * filled, ANSI_BOLD_CYAN) + paint("─" * (bar_width - filled), ANSI_DIM)

    lines = [paint(header, ANSI_BOLD_CYAN), bar, paint(truncate(label, width), ANSI_DIM)]
    if not tasks:
        lines.append(truncate("タスクはまだありません", width))
        return lines

    completed_ids = {str(t.get("id")) for t in tasks if t.get("status") == "completed"}
    rows = [_task_row(t, completed_ids, width, paint) for t in tasks]
    focus = next((i for i, t in enumerate(tasks) if t.get("status") == "in_progress"), None)
    capacity = len(rows) if height is None else max(1, height - HEADER_LINES)
    start, end = visible_range(len(rows), capacity, focus)
    return lines + rows[start:end]


def _task_row(task: dict, completed_ids: set, width: int, paint) -> str:
    status = task.get("status", "pending")
    mark = MARKS.get(status, "?")
    if status == "in_progress":
        text = task.get("activeForm") or task.get("subject", "")
    else:
        text = task.get("subject", "")
    waiting = [str(b) for b in task.get("blockedBy", []) if str(b) not in completed_ids]
    suffix = "  ⟵ " + ",".join(f"#{b}" for b in waiting) if waiting and status == "pending" else ""

    prefix = f"{str(task.get('id', '')):>2} {mark} "
    body_width = width - display_width(prefix) - display_width(suffix)
    if body_width < 4:
        suffix = ""
        body_width = width - display_width(prefix)
    body = truncate(text, max(0, body_width))
    row = prefix + body

    if status == "completed":
        return paint(row, ANSI_DIM)
    if status == "in_progress":
        return paint(row, ANSI_BOLD_CYAN)
    return row + paint(suffix, ANSI_YELLOW)



def pick_target(panes: list, context_pane_id: Optional[str]) -> Optional[str]:
    """どのエージェントのタスクを出すか決める。

    キーは hunk など別ペインから押されることもあるので、起点がエージェントで
    なければ同じタブのエージェントを探す。
    """
    context = next((p for p in panes if p.get("pane_id") == context_pane_id), None)
    if context is None:
        return None
    if context.get("agent"):
        return context["pane_id"]
    agent = next((p for p in panes if p.get("agent") and p.get("tab_id") == context.get("tab_id")), None)
    return agent["pane_id"] if agent else None


def find_existing_pane(panes: list, tab_id: Optional[str]) -> Optional[str]:
    pane = next((p for p in panes if p.get("label") == PANE_LABEL and p.get("tab_id") == tab_id), None)
    return pane["pane_id"] if pane else None


def shrink_amount(layout: dict, pane_id: str, target_width: int) -> Optional[float]:
    """split 直後の Tasks ペインを target_width 列まで縮める resize 量を返す。

    herdr の split は半分の幅で開き、resize の --amount は親 split の比率の増減なので、
    列数を比率に換算する。
    """
    pane = next((p for p in layout.get("panes", []) if p.get("pane_id") == pane_id), None)
    if pane is None:
        return None
    rect = pane["rect"]
    if rect["width"] <= target_width:
        return None
    right_edge = rect["x"] + rect["width"]
    parents = [
        s["rect"] for s in layout.get("splits", [])
        if s.get("direction") == "right"
        and s["rect"]["x"] <= rect["x"]
        and s["rect"]["x"] + s["rect"]["width"] == right_edge
        and s["rect"]["y"] <= rect["y"] < s["rect"]["y"] + s["rect"]["height"]
    ]
    if not parents:
        return None
    parent = min(parents, key=lambda r: r["width"])
    return (rect["width"] - target_width) / parent["width"]


def run_herdr_json(args: list) -> Optional[dict]:
    result = subprocess.run([herdr_bin(), *args], text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    if result.returncode != 0:
        return None
    try:
        return json.loads(result.stdout).get("result")
    except ValueError:
        return None


def auto_open_target(event: dict, panes: list) -> Optional[str]:
    # agent_detected は Claude の終了時 (released) にも来るので、それでは開かない。
    data = event.get("data") or {}
    if data.get("agent") != "claude" or data.get("released"):
        return None
    pane = next((p for p in panes if p.get("pane_id") == data.get("pane_id")), None)
    if pane is None or find_existing_pane(panes, pane.get("tab_id")):
        return None
    return pane["pane_id"]


def auto_close_target(event: dict, panes: list) -> Optional[str]:
    # released のイベントでは agent が外れていることがあるので、agent 名では絞らない。
    data = event.get("data") or {}
    if not data.get("released"):
        return None
    pane = next((p for p in panes if p.get("pane_id") == data.get("pane_id")), None)
    if pane is None:
        return None
    tab_id = pane.get("tab_id")
    # 同じタブで別のエージェントが動いていれば、Tasks はまだ使われているので残す。
    if any(p.get("agent") and p.get("tab_id") == tab_id and p is not pane for p in panes):
        return None
    return find_existing_pane(panes, tab_id)


def herdr_bin() -> str:
    return os.environ.get("HERDR_BIN_PATH") or "herdr"


def list_panes() -> list:
    result = subprocess.run([herdr_bin(), "pane", "list"], text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    if result.returncode != 0:
        return []
    try:
        return json.loads(result.stdout)["result"]["panes"]
    except (ValueError, KeyError, TypeError):
        return []


def toggle() -> int:
    panes = list_panes()
    focused = next((p for p in panes if p.get("focused")), None)
    context_id = os.environ.get("HERDR_PANE_ID") or (focused or {}).get("pane_id")
    context = next((p for p in panes if p.get("pane_id") == context_id), focused)
    tab_id = (context or {}).get("tab_id") or os.environ.get("HERDR_TAB_ID")

    existing = find_existing_pane(panes, tab_id)
    if existing:
        subprocess.run([herdr_bin(), "pane", "close", existing])
        return 0

    target = pick_target(panes, context_id) or context_id
    if not target:
        print("claude-tasks: 対象のペインが見つかりません", file=sys.stderr)
        return 1
    open_pane(target)
    return 0


def auto_open() -> int:
    try:
        event = json.loads(os.environ.get("HERDR_PLUGIN_EVENT_JSON") or "{}")
    except ValueError:
        return 0
    target = auto_open_target(event, list_panes())
    if target:
        open_pane(target)
    return 0


def auto_close() -> int:
    try:
        event = json.loads(os.environ.get("HERDR_PLUGIN_EVENT_JSON") or "{}")
    except ValueError:
        return 0
    target = auto_close_target(event, list_panes())
    if target:
        subprocess.run([herdr_bin(), "pane", "close", target],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return 0


def open_pane(target: str) -> None:
    # --no-focus: 表示専用なので、開いた後もエージェントへそのまま入力を続けられるようにする。
    opened = run_herdr_json([
        "plugin", "pane", "open",
        "--plugin", PLUGIN_ID, "--entrypoint", PANE_ENTRYPOINT,
        "--placement", "split", "--direction", "right", "--no-focus",
        "--target-pane", target, "--env", f"{TARGET_ENV}={target}",
    ])
    pane_id = (((opened or {}).get("plugin_pane") or {}).get("pane") or {}).get("pane_id")
    if pane_id:
        _shrink(pane_id)


def _shrink(pane_id: str) -> None:
    layout = (run_herdr_json(["pane", "layout", "--pane", pane_id]) or {}).get("layout") or {}
    amount = shrink_amount(layout, pane_id, PANE_TARGET_WIDTH)
    if amount:
        subprocess.run([herdr_bin(), "pane", "resize", "--pane", pane_id, "--direction", "right",
                        "--amount", f"{amount:.4f}"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def snapshot(target: Optional[str], width: int, height: int) -> list:
    pane = next((p for p in list_panes() if p.get("pane_id") == target), None) if target else None
    if pane is None:
        return render([], width, height, agent="対象ペインが見つかりません")
    session = (pane.get("agent_session") or {}).get("value")
    agent = pane.get("agent")
    if not session:
        return render([], width, height, agent=agent or "エージェント未検出")
    root = find_tasks_root(claude_config_dirs(), session)
    tasks = load_tasks(resolve_task_dir(root, session))
    # Claude Code が会話の話題をターミナルのタイトルにするので、それをタスク群の大枠として出す。
    return render(tasks, width, height, agent=agent, status=pane.get("agent_status"),
                  title=pane.get("terminal_title_stripped"))


def run_pane() -> int:
    # 開いた時点ではフォーカスがこのペインにあり得るため、対象は toggle から env で受け取る。
    target = os.environ.get(TARGET_ENV)
    restore = _enter_cbreak()
    sys.stdout.write("\x1b[?25l")
    last = None
    try:
        while True:
            size = shutil.get_terminal_size((40, 20))
            lines = snapshot(target, size.columns, size.lines)
            frame = "\r\n".join(lines)
            if frame != last:
                sys.stdout.write("\x1b[H\x1b[2J" + frame)
                sys.stdout.flush()
                last = frame
            if _wait_for_quit(POLL_SECONDS):
                return 0
    except KeyboardInterrupt:
        return 0
    finally:
        sys.stdout.write("\x1b[?25h" + ANSI_RESET + "\r\n")
        sys.stdout.flush()
        if restore:
            restore()


def _enter_cbreak():
    if not sys.stdin.isatty():
        return None
    import termios
    import tty

    fd = sys.stdin.fileno()
    saved = termios.tcgetattr(fd)
    tty.setcbreak(fd)
    return lambda: termios.tcsetattr(fd, termios.TCSADRAIN, saved)


def _wait_for_quit(timeout: float) -> bool:
    if not sys.stdin.isatty():
        time.sleep(timeout)
        return False
    ready, _, _ = select.select([sys.stdin], [], [], timeout)
    if not ready:
        return False
    return sys.stdin.read(1) in ("q", "\x03", "\x04")


def main(argv: list) -> int:
    commands = {"toggle": toggle, "pane": run_pane, "auto-open": auto_open, "auto-close": auto_close}
    if len(argv) != 1 or argv[0] not in commands:
        print("usage: claude_tasks.py toggle|pane|auto-open|auto-close", file=sys.stderr)
        return 2
    return commands[argv[0]]()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
