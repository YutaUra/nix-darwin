# 使い方: github-runner-metrics <出力ファイル> <状態ディレクトリ> <runner 名>...
# self-hosted runner の状態とジョブの件数を、node_exporter の textfile collector が読む形式で書き出す。
# GitHub の API から取らない理由: runner 用の PAT とは別に、Actions を読める秘密を PC に置くことになるため。
set -euo pipefail

out="$1"
state_dir="$2"
shift 2
runners=("$@")

cgroup_root="${CGROUP_ROOT:-/sys/fs/cgroup/system.slice}"
proc_root="${PROC_ROOT:-/proc}"
journalctl="${JOURNALCTL:-journalctl}"

counters="$state_dir/counters"
cursor_file="$state_dir/cursor"

# ephemeral の runner はジョブごとにサービスが再起動して cgroup の値が 0 に戻るため、
# ジョブの件数は journal を cursor から読み進め、合計を状態ファイルに持ち越す。
declare -A jobs=() duration=() started=() last_completed=()
if [[ -f "$counters" ]]; then
  while IFS=$'\t' read -r kind key value; do
    case "$kind" in
      jobs) jobs[$key]="$value" ;;
      duration) duration[$key]="$value" ;;
      started) started[$key]="$value" ;;
      last) last_completed[$key]="$value" ;;
    esac
  done <"$counters"
fi

args=(-o json --no-pager -u 'github-runner-*.service')
[[ -s "$cursor_file" ]] && args+=("--after-cursor=$(<"$cursor_file")")

cursor=""
while IFS=$'\t' read -r unit usec entry_cursor message; do
  cursor="$entry_cursor"
  runner="${unit#github-runner-}"
  runner="${runner%.service}"
  sec=$((usec / 1000000))
  if [[ "$message" =~ :\ Running\ job:\  ]]; then
    started[$runner]="$sec"
  elif [[ "$message" =~ :\ Job\ .+\ completed\ with\ result:\ ([A-Za-z]+)$ ]]; then
    key="$runner|${BASH_REMATCH[1]}"
    jobs[$key]=$(( ${jobs[$key]:-0} + 1 ))
    if [[ -n "${started[$runner]:-}" ]]; then
      duration[$key]=$(( ${duration[$key]:-0} + sec - ${started[$runner]} ))
      unset "started[$runner]"
    fi
    last_completed[$runner]="$sec"
  fi
done < <("$journalctl" "${args[@]}" | jq -r 'select(.MESSAGE | type == "string") | [._SYSTEMD_UNIT, .__REALTIME_TIMESTAMP, .__CURSOR, .MESSAGE] | @tsv')

tmp="$(mktemp "$out.XXXXXX")"
state_tmp="$(mktemp "$counters.XXXXXX")"
trap 'rm -f "$tmp" "$state_tmp"' EXIT

{
  for key in "${!jobs[@]}"; do printf 'jobs\t%s\t%s\n' "$key" "${jobs[$key]}"; done
  for key in "${!duration[@]}"; do printf 'duration\t%s\t%s\n' "$key" "${duration[$key]}"; done
  for key in "${!started[@]}"; do printf 'started\t%s\t%s\n' "$key" "${started[$key]}"; done
  for key in "${!last_completed[@]}"; do printf 'last\t%s\t%s\n' "$key" "${last_completed[$key]}"; done
} >"$state_tmp"

read_value() { # read_value <ファイル> <既定値>
  if [[ -r "$1" ]]; then cat "$1"; else echo "$2"; fi
}

{
  echo "# HELP github_runner_up Whether the runner listener process is running."
  echo "# TYPE github_runner_up gauge"
  echo "# HELP github_runner_busy Whether the runner is running a job."
  echo "# TYPE github_runner_busy gauge"
  echo "# HELP github_runner_memory_bytes Memory used by the runner service cgroup."
  echo "# TYPE github_runner_memory_bytes gauge"
  echo "# HELP github_runner_memory_limit_bytes MemoryMax of the runner service cgroup."
  echo "# TYPE github_runner_memory_limit_bytes gauge"
  echo "# HELP github_runner_cpu_seconds_total CPU time of the runner service cgroup. Resets after every job."
  echo "# TYPE github_runner_cpu_seconds_total counter"
  echo "# HELP github_runner_oom_kills_total OOM kills in the runner service cgroup. Resets after every job."
  echo "# TYPE github_runner_oom_kills_total counter"
  for runner in "${runners[@]}"; do
    dir="$cgroup_root/github-runner-$runner.service"
    up=0
    busy=0
    if [[ -r "$dir/cgroup.procs" ]]; then
      while read -r pid; do
        case "$(read_value "$proc_root/$pid/comm" "")" in
          Runner.Listener) up=1 ;;
          Runner.Worker) busy=1 ;;
        esac
      done <"$dir/cgroup.procs"
    fi
    limit="$(read_value "$dir/memory.max" 0)"
    [[ "$limit" == max ]] && limit=+Inf
    usage_usec="$(awk '$1 == "usage_usec" { print $2 }' "$dir/cpu.stat" 2>/dev/null || true)"
    oom_kills="$(awk '$1 == "oom_kill" { print $2 }' "$dir/memory.events" 2>/dev/null || true)"
    echo "github_runner_up{runner=\"$runner\"} $up"
    echo "github_runner_busy{runner=\"$runner\"} $busy"
    echo "github_runner_memory_bytes{runner=\"$runner\"} $(read_value "$dir/memory.current" 0)"
    echo "github_runner_memory_limit_bytes{runner=\"$runner\"} $limit"
    echo "github_runner_cpu_seconds_total{runner=\"$runner\"} $(awk -v u="${usage_usec:-0}" 'BEGIN { print u / 1000000 }')"
    echo "github_runner_oom_kills_total{runner=\"$runner\"} ${oom_kills:-0}"
  done

  echo "# HELP github_runner_jobs_total Jobs completed by the runner, by result."
  echo "# TYPE github_runner_jobs_total counter"
  for key in "${!jobs[@]}"; do
    echo "github_runner_jobs_total{runner=\"${key%%|*}\",result=\"${key#*|}\"} ${jobs[$key]}"
  done
  echo "# HELP github_runner_job_duration_seconds_sum Total seconds from job start to completion, by result."
  echo "# TYPE github_runner_job_duration_seconds_sum counter"
  for key in "${!duration[@]}"; do
    echo "github_runner_job_duration_seconds_sum{runner=\"${key%%|*}\",result=\"${key#*|}\"} ${duration[$key]}"
  done
  echo "# HELP github_runner_last_job_completed_timestamp_seconds When the runner last completed a job."
  echo "# TYPE github_runner_last_job_completed_timestamp_seconds gauge"
  for runner in "${!last_completed[@]}"; do
    echo "github_runner_last_job_completed_timestamp_seconds{runner=\"$runner\"} ${last_completed[$runner]}"
  done
} >"$tmp"

# 書き出しが全部終わってから状態と cursor を進める。途中で落ちても、次の回に同じ行から読み直せる。
chmod 644 "$tmp"
mv "$state_tmp" "$counters"
[[ -n "$cursor" ]] && printf '%s' "$cursor" >"$cursor_file"
mv "$tmp" "$out"
trap - EXIT
