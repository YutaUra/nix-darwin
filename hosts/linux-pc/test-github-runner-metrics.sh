#!/usr/bin/env bash
# github-runner-metrics の振る舞いテスト
# 使い方: test-github-runner-metrics.sh <対象スクリプト>
# cgroup・/proc・journalctl を CGROUP_ROOT / PROC_ROOT / JOURNALCTL で差し替えて動かす。
set -u
SCRIPT="$1"
PASS=0; FAIL=0
assert_line() { # assert_line <説明> <出力ファイル> <期待する行>
  if grep -qxF -- "$3" "$2"; then PASS=$((PASS+1)); echo "ok: $1"
  else FAIL=$((FAIL+1)); echo "NG: $1（期待: $3）"; grep -F -- "${3%% *}" "$2" | sed 's/^/    実際: /'; fi
}
assert_no_match() { # assert_no_match <説明> <出力ファイル> <含まれてはいけない文字列>
  if grep -qF -- "$3" "$2"; then FAIL=$((FAIL+1)); echo "NG: $1"
  else PASS=$((PASS+1)); echo "ok: $1"; fi
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export CGROUP_ROOT="$WORK/cgroup" PROC_ROOT="$WORK/proc" JOURNALCTL="$WORK/journalctl"
STATE="$WORK/state"; OUT="$WORK/out.prom"; JOURNAL="$WORK/journal.jsonl"
mkdir -p "$STATE"

# 指定した cursor より後の行だけを返す、journalctl の代わり。cursor は行番号にしている。
cat >"$JOURNALCTL" <<EOF
#!/usr/bin/env bash
after=0
for a in "\$@"; do case "\$a" in --after-cursor=*) after="\${a#--after-cursor=}" ;; esac; done
tail -n +"\$((after + 1))" "$JOURNAL"
EOF
chmod +x "$JOURNALCTL"

add_proc() { # add_proc <runner> <pid> <comm>
  mkdir -p "$PROC_ROOT/$2"; echo "$3" >"$PROC_ROOT/$2/comm"
  echo "$2" >>"$CGROUP_ROOT/github-runner-$1.service/cgroup.procs"
}
add_cgroup() { # add_cgroup <runner> <memory.current> <memory.max> <oom_kill> <usage_usec>
  local d="$CGROUP_ROOT/github-runner-$1.service"
  mkdir -p "$d"; : >"$d/cgroup.procs"
  echo "$2" >"$d/memory.current"; echo "$3" >"$d/memory.max"
  printf 'low 0\nhigh 0\nmax 0\noom 0\noom_kill %s\n' "$4" >"$d/memory.events"
  printf 'usage_usec %s\nuser_usec 0\nsystem_usec 0\n' "$5" >"$d/cpu.stat"
}
log() { # log <runner> <時刻(秒)> <メッセージ>
  local n; n=$(( $(wc -l <"$JOURNAL" 2>/dev/null || echo 0) + 1 ))
  printf '{"_SYSTEMD_UNIT":"github-runner-%s.service","__REALTIME_TIMESTAMP":"%s000000","__CURSOR":"%s","MESSAGE":"%s"}\n' "$1" "$2" "$n" "$3" >>"$JOURNAL"
}

# --- runner の状態: cgroup とプロセスから ---
add_cgroup linux-pc-1 104857600 8589934592 0 2500000
add_proc linux-pc-1 101 Runner.Listener
add_cgroup linux-pc-2 2147483648 8589934592 1 10000000
add_proc linux-pc-2 201 Runner.Listener
add_proc linux-pc-2 202 Runner.Worker
: >"$JOURNAL"
"$SCRIPT" "$OUT" "$STATE" linux-pc-1 linux-pc-2 linux-pc-3

assert_line "Listener がいる runner は up" "$OUT" 'github_runner_up{runner="linux-pc-1"} 1'
assert_line "Worker がいない runner は待機中" "$OUT" 'github_runner_busy{runner="linux-pc-1"} 0'
assert_line "Worker がいる runner は実行中" "$OUT" 'github_runner_busy{runner="linux-pc-2"} 1'
assert_line "cgroup が無い runner は down" "$OUT" 'github_runner_up{runner="linux-pc-3"} 0'
assert_line "cgroup が無い runner は実行中ではない" "$OUT" 'github_runner_busy{runner="linux-pc-3"} 0'
assert_line "メモリ使用量を出す" "$OUT" 'github_runner_memory_bytes{runner="linux-pc-2"} 2147483648'
assert_line "メモリ上限を出す" "$OUT" 'github_runner_memory_limit_bytes{runner="linux-pc-2"} 8589934592'
assert_line "OOM kill の回数を出す" "$OUT" 'github_runner_oom_kills_total{runner="linux-pc-2"} 1'
assert_line "CPU 時間を秒で出す" "$OUT" 'github_runner_cpu_seconds_total{runner="linux-pc-1"} 2.5'

# --- メモリ上限が無い（max）ときは +Inf ---
echo max >"$CGROUP_ROOT/github-runner-linux-pc-1.service/memory.max"
"$SCRIPT" "$OUT" "$STATE" linux-pc-1
assert_line "メモリ上限が無いときは +Inf" "$OUT" 'github_runner_memory_limit_bytes{runner="linux-pc-1"} +Inf'

# --- ジョブの件数と所要時間: journal から ---
log linux-pc-1 1000 "√ Runner successfully added"
log linux-pc-1 1010 "2026-12-05 14:17:04Z: Running job: sync"
log linux-pc-1 1033 "2026-12-05 14:17:27Z: Job sync completed with result: Succeeded"
log linux-pc-2 1100 "2026-12-05 14:18:00Z: Running job: preview"
log linux-pc-2 1160 "2026-12-05 14:19:00Z: Job preview completed with result: Failed"
"$SCRIPT" "$OUT" "$STATE" linux-pc-1 linux-pc-2
assert_line "成功したジョブを数える" "$OUT" 'github_runner_jobs_total{runner="linux-pc-1",result="Succeeded"} 1'
assert_line "失敗したジョブを数える" "$OUT" 'github_runner_jobs_total{runner="linux-pc-2",result="Failed"} 1'
assert_line "開始から完了までの秒数を足し込む" "$OUT" 'github_runner_job_duration_seconds_sum{runner="linux-pc-1",result="Succeeded"} 23'
assert_line "最後にジョブが終わった時刻を出す" "$OUT" 'github_runner_last_job_completed_timestamp_seconds{runner="linux-pc-2"} 1160'
assert_no_match "ジョブ以外の行は数えない" "$OUT" 'result="Runner'

# --- 2 回目: 前回読んだ行は数え直さず、新しい行だけを足す ---
log linux-pc-1 1200 "2026-12-05 14:20:00Z: Running job: sync"
log linux-pc-1 1210 "2026-12-05 14:20:10Z: Job sync completed with result: Succeeded"
"$SCRIPT" "$OUT" "$STATE" linux-pc-1 linux-pc-2
assert_line "新しいジョブだけを足し込む" "$OUT" 'github_runner_jobs_total{runner="linux-pc-1",result="Succeeded"} 2'
assert_line "所要時間も新しいジョブの分だけ足す" "$OUT" 'github_runner_job_duration_seconds_sum{runner="linux-pc-1",result="Succeeded"} 33'
assert_line "前回の失敗は数え直さない" "$OUT" 'github_runner_jobs_total{runner="linux-pc-2",result="Failed"} 1'

# --- journal に新しい行が無くても値を保つ ---
"$SCRIPT" "$OUT" "$STATE" linux-pc-1 linux-pc-2
assert_line "新しい行が無くても件数を保つ" "$OUT" 'github_runner_jobs_total{runner="linux-pc-1",result="Succeeded"} 2'

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
