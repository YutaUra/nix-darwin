"""Claude Code セッション配下のプロセスの CPU / メモリを statusLine 用 1 行に要約する。

自分 (statusLine プロセス) の祖先にいる claude を本体とし、その子孫を
MCP サーバーとそれ以外 (Bash ツール・バックグラウンドタスク等) に分けて合計する。
"""

import ctypes
import json
import os
import subprocess
import sys
import time
from dataclasses import dataclass, field

KIB = 1024
KIB_PER_MIB = 1024
KIB_PER_GIB = 1024 * 1024
CLAUDE_EXECUTABLE_NAMES = {"claude", ".claude-wrapped"}
CACHE_DIR = os.path.expanduser("~/.cache/claude-proc-stats")
ERROR_LOG_PATH = os.path.join(CACHE_DIR, "last-error.log")

# claude-powerline の capsule スタイルと同じ Nerd Font の半円グリフ。
CAPSULE_LEFT = "\ue0b6"
CAPSULE_RIGHT = "\ue0b4"
ANSI_RESET = "\x1b[0m"
# 独自色にせず tokyo-night の 1 行目で未使用の配色を借りる (同じテーマとして馴染ませるため)。
BUCKET_COLORS = {
    "claude": ("#292e42", "#bb9af7"),  # version セグメント
    "tools": ("#1f2e2a", "#9ece6a"),  # cacheTimer セグメント
    "mcp": ("#2a3d3d", "#73daca"),  # outputStyle セグメント
}


@dataclass
class Proc:
    pid: int
    ppid: int
    args: str
    cpu: float = 0.0
    mem_kb: int = 0


@dataclass
class Usage:
    cpu_seconds: float
    mem_kb: int


@dataclass
class Bucket:
    cpu: float = 0.0
    mem_kb: int = 0
    count: int = 0
    cpu_known: bool = True

    def add(self, proc):
        if proc.cpu is None:
            self.cpu_known = False
        else:
            self.cpu += proc.cpu
        self.mem_kb += proc.mem_kb
        self.count += 1


@dataclass
class SessionStats:
    claude: Bucket = field(default_factory=Bucket)
    tools: Bucket = field(default_factory=Bucket)
    mcp: Bucket = field(default_factory=Bucket)


@dataclass
class CollectResult:
    line: str = None
    error: str = None
    claude_pid: int = None
    cpu_seconds: dict = field(default_factory=dict)


def parse_ps(output):
    procs = {}
    for line in output.splitlines():
        parts = line.split(None, 2)
        if len(parts) < 3:
            continue
        try:
            proc = Proc(int(parts[0]), int(parts[1]), parts[2])
        except ValueError:
            continue
        procs[proc.pid] = proc
    return procs


def is_claude(proc):
    tokens = proc.args.split()
    if not tokens:
        return False
    names = [os.path.basename(token) for token in tokens[:2]]
    if names[0] in CLAUDE_EXECUTABLE_NAMES:
        return True
    # nix の claude-code は node スクリプトとして起動されることがあるため 2 番目の引数も見る。
    return names[0].startswith("node") and len(names) > 1 and names[1] in CLAUDE_EXECUTABLE_NAMES


def is_mcp_server(proc):
    # claude の MCP 設定を読まない理由: 毎ターン走るので設定の突き合わせは割に合わず、名前の慣習で十分当たる。
    return "mcp" in proc.args.lower()


def ancestors(procs, pid):
    seen = set()
    while pid in procs and pid not in seen:
        seen.add(pid)
        yield procs[pid]
        pid = procs[pid].ppid


def descendants(children, pid):
    stack = list(children.get(pid, []))
    while stack:
        proc = stack.pop()
        yield proc
        stack.extend(children.get(proc.pid, []))


def classify(procs, self_pid):
    chain = list(ancestors(procs, self_pid))
    claude_index = next((i for i, proc in enumerate(chain) if is_claude(proc)), None)
    if claude_index is None:
        return None
    claude = chain[claude_index]
    # statusLine 自身 (と起動元の sh) を数えると描画のたびに自分の負荷が混ざるため除外する。
    own_subtree_root = chain[claude_index - 1].pid if claude_index > 0 else None

    children = {}
    for proc in procs.values():
        children.setdefault(proc.ppid, []).append(proc)

    groups = {"claude": [claude], "tools": [], "mcp": []}
    for child in children.get(claude.pid, []):
        if child.pid == own_subtree_root:
            continue
        group = groups["mcp"] if is_mcp_server(child) else groups["tools"]
        group.extend([child, *descendants(children, child.pid)])
    return groups


def apply_usage(procs, usage, previous_cpu, elapsed_seconds):
    for proc in procs:
        sample = usage.get(proc.pid)
        proc.mem_kb = sample.mem_kb if sample else 0
        if previous_cpu is None or not elapsed_seconds:
            proc.cpu = None
            continue
        if sample is None:
            proc.cpu = 0.0
            continue
        # 前回記録にない pid は前回描画より後に起動したとみなし、CPU 時間をすべてこの区間に計上する。
        consumed = sample.cpu_seconds - previous_cpu.get(proc.pid, 0.0)
        proc.cpu = max(consumed, 0.0) / elapsed_seconds * 100


def summarize(groups):
    stats = SessionStats()
    for name in ("claude", "tools", "mcp"):
        bucket = getattr(stats, name)
        for proc in groups[name]:
            bucket.add(proc)
    return stats


def format_memory(mem_kb):
    if mem_kb >= KIB_PER_GIB:
        return f"{mem_kb / KIB_PER_GIB:.1f}G"
    return f"{mem_kb / KIB_PER_MIB:.0f}M"


def format_bucket(label, bucket, show_count):
    name = f"{label}({bucket.count})" if show_count else label
    parts = [name]
    # CPU 不明時に "-%" を出さない理由: 値なのか未計測なのか読み取れず紛らわしい。
    if bucket.cpu_known:
        parts.append(f"{bucket.cpu:.0f}%")
    parts.append(format_memory(bucket.mem_kb))
    return " ".join(parts)


def ansi_rgb(kind, hex_color):
    red, green, blue = (int(hex_color[i:i + 2], 16) for i in (1, 3, 5))
    return f"\x1b[{kind};2;{red};{green};{blue}m"


def capsule(text, bg, fg):
    edge = ansi_rgb(38, bg)
    return (
        f"{edge}{CAPSULE_LEFT}{ANSI_RESET}"
        f"{ansi_rgb(48, bg)}{ansi_rgb(38, fg)} {text} {ANSI_RESET}"
        f"{edge}{CAPSULE_RIGHT}{ANSI_RESET}"
    )


def format_stats(stats):
    buckets = [
        ("claude", stats.claude, False),
        ("tools", stats.tools, True),
        ("mcp", stats.mcp, True),
    ]
    return " ".join(
        capsule(format_bucket(label, bucket, show_count), *BUCKET_COLORS[label])
        for label, bucket, show_count in buckets
    )


def collect(run, sampler, self_pid, previous, now):
    returncode, stdout, stderr = run()
    if returncode != 0:
        return CollectResult(error=f"ps exit={returncode} stderr={stderr.strip()!r} stdout_head={stdout[:200]!r}")
    procs = parse_ps(stdout)
    groups = classify(procs, self_pid)
    if groups is None:
        chain = " <- ".join(f"{p.pid}:{p.args}" for p in ancestors(procs, self_pid))
        return CollectResult(error=f"claude not found; parsed={len(procs)} ancestors={chain}")

    members = groups["claude"] + groups["tools"] + groups["mcp"]
    usage = {}
    for proc in members:
        sample = sampler(proc.pid)
        if sample is not None:
            usage[proc.pid] = sample

    previous_cpu = elapsed = None
    if previous is not None:
        previous_cpu = {int(pid): seconds for pid, seconds in previous["cpu"].items()}
        elapsed = now - previous["time"]
    apply_usage(members, usage, previous_cpu, elapsed)
    return CollectResult(
        line=format_stats(summarize(groups)),
        claude_pid=groups["claude"][0].pid,
        cpu_seconds={pid: sample.cpu_seconds for pid, sample in usage.items()},
    )


def run_ps():
    # rss / pcpu を ps から取らない理由: macOS 27 では非特権の ps が他プロセスの
    # rss を "requires entitlement" で拒否し、pcpu も 0.0 しか返さない。
    result = subprocess.run(
        ["ps", "-A", "-o", "pid=,ppid=,args="],
        capture_output=True, text=True, timeout=2,
    )
    return result.returncode, result.stdout, result.stderr


class _RUsageInfoV2(ctypes.Structure):
    _fields_ = [("ri_uuid", ctypes.c_uint8 * 16)] + [(name, ctypes.c_uint64) for name in (
        "ri_user_time ri_system_time ri_pkg_idle_wkups ri_interrupt_wkups ri_pageins ri_wired_size "
        "ri_resident_size ri_phys_footprint ri_proc_start_abstime ri_proc_exit_abstime "
        "ri_child_user_time ri_child_system_time ri_child_pkg_idle_wkups ri_child_interrupt_wkups "
        "ri_child_pageins ri_child_elapsed_abstime ri_diskio_bytesread ri_diskio_byteswritten"
    ).split()]


class _MachTimebaseInfo(ctypes.Structure):
    _fields_ = [("numer", ctypes.c_uint32), ("denom", ctypes.c_uint32)]


def make_darwin_sampler():
    # psutil を使わない理由: 必要なのは proc_pid_rusage だけで、依存を増やすほどではない。
    libproc = ctypes.CDLL("/usr/lib/libproc.dylib")
    libsystem = ctypes.CDLL("/usr/lib/libSystem.B.dylib")
    timebase = _MachTimebaseInfo()
    libsystem.mach_timebase_info(ctypes.byref(timebase))
    # ri_user_time は ns ではなく mach tick 単位 (Apple Silicon では 1 tick ≒ 41.7ns)。
    seconds_per_tick = timebase.numer / timebase.denom / 1e9
    RUSAGE_INFO_V2 = 2

    def sample(pid):
        info = _RUsageInfoV2()
        if libproc.proc_pid_rusage(pid, RUSAGE_INFO_V2, ctypes.byref(info)) != 0:
            return None
        # rss ではなく phys_footprint を使う理由: 共有ページを二重計上せず、
        # Activity Monitor の「メモリ」列と同じ値になるため。
        return Usage(
            cpu_seconds=(info.ri_user_time + info.ri_system_time) * seconds_per_tick,
            mem_kb=info.ri_phys_footprint // KIB,
        )

    return sample


def make_linux_sampler():
    ticks_per_second = os.sysconf("SC_CLK_TCK")

    def sample(pid):
        try:
            with open(f"/proc/{pid}/stat") as stat_file:
                # comm に空白や括弧が入りうるため、最後の ')' 以降をフィールドとして読む。
                fields = stat_file.read().rsplit(")", 1)[1].split()
            with open(f"/proc/{pid}/status") as status_file:
                rss_line = next((line for line in status_file if line.startswith("VmRSS:")), "VmRSS: 0 kB")
        except OSError:
            return None
        utime, stime = int(fields[11]), int(fields[12])
        return Usage(cpu_seconds=(utime + stime) / ticks_per_second, mem_kb=int(rss_line.split()[1]))

    return sample


def sample_path(claude_pid):
    return os.path.join(CACHE_DIR, f"sample-{claude_pid}.json")


def read_previous(claude_pid):
    try:
        with open(sample_path(claude_pid)) as sample_file:
            return json.load(sample_file)
    except (OSError, ValueError):
        return None


def write_json(path, payload):
    os.makedirs(CACHE_DIR, exist_ok=True)
    with open(path, "w") as out:
        json.dump(payload, out)


def write_error_log(message):
    # stderr に出さずファイルに残す理由: statusLine の stderr は Claude Code に
    # 捨てられ、表示が空になる原因を後から追えないため。
    os.makedirs(CACHE_DIR, exist_ok=True)
    with open(ERROR_LOG_PATH, "w") as log:
        log.write(message + "\n")


def main():
    # statusLine は毎ターン呼ばれるため、失敗しても例外で落とさず何も出さない。
    try:
        sampler = make_darwin_sampler() if sys.platform == "darwin" else make_linux_sampler()
        now = time.time()
        # 前回値は claude の pid ごとに持つ。並行する別セッションの値と混ざらないようにするため。
        ps_result = run_ps()
        procs = parse_ps(ps_result[1])
        groups = classify(procs, os.getpid()) if ps_result[0] == 0 else None
        previous = read_previous(groups["claude"][0].pid) if groups else None
        result = collect(lambda: ps_result, sampler, os.getpid(), previous, now)
    except Exception as exc:
        result = CollectResult(error=f"exception: {exc!r}")

    if result.line is None:
        try:
            write_error_log(result.error)
        except OSError:
            pass
        return
    print(result.line)
    try:
        write_json(sample_path(result.claude_pid), {"time": now, "cpu": result.cpu_seconds})
    except OSError:
        pass


if __name__ == "__main__":
    main()
    sys.exit(0)
