# 使い方: claude-session-metrics <出力ファイル>
# linux-pc で動いている Claude Code のプロセスを種類とプロジェクトごとに数え、
# node_exporter の textfile collector が読む形式で書き出す。
set -euo pipefail

out="$1"
tmp="$(mktemp "$out.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

declare -A sessions=()
declare -A memory=()
remote_control_up=0

while read -r pid args; do
  exe="$(readlink "/proc/$pid/exe" 2>/dev/null || true)"
  case "$exe" in
    *-claude-code-*/bin/.claude-wrapped | */bin/claude) ;;
    *) continue ;;
  esac

  if [[ " $args " == *" remote-control "* ]]; then
    remote_control_up=1
    continue
  fi
  if [[ " $args " == *" --sdk-url "* ]]; then
    kind=remote
  elif [[ " $args " == *" --print "* || " $args " == *" -p "* ]]; then
    kind=print
  else
    kind=interactive
  fi

  cwd="$(readlink "/proc/$pid/cwd" 2>/dev/null || echo unknown)"
  project="$(basename "$cwd")"
  # ホームで起動したセッションがユーザー名のプロジェクトに見えないようにする。
  owner_home="$(getent passwd "$(stat -c %U "/proc/$pid")" | cut -d: -f6)"
  [ "$cwd" = "$owner_home" ] && project="~"
  rss_kb="$(awk '/^VmRSS:/ { print $2 }' "/proc/$pid/status" 2>/dev/null || echo 0)"

  key="$kind|$project"
  sessions[$key]=$(( ${sessions[$key]:-0} + 1 ))
  memory[$key]=$(( ${memory[$key]:-0} + ${rss_kb:-0} * 1024 ))
done < <(ps -eo pid=,args=)

{
  echo "# HELP claude_code_sessions Number of running Claude Code sessions by kind and project."
  echo "# TYPE claude_code_sessions gauge"
  for key in "${!sessions[@]}"; do
    echo "claude_code_sessions{kind=\"${key%%|*}\",project=\"${key#*|}\"} ${sessions[$key]}"
  done
  echo "# HELP claude_code_memory_bytes Resident memory of Claude Code sessions by kind and project."
  echo "# TYPE claude_code_memory_bytes gauge"
  for key in "${!memory[@]}"; do
    echo "claude_code_memory_bytes{kind=\"${key%%|*}\",project=\"${key#*|}\"} ${memory[$key]}"
  done
  echo "# HELP claude_code_remote_control_up Whether a claude remote-control process is running."
  echo "# TYPE claude_code_remote_control_up gauge"
  echo "claude_code_remote_control_up $remote_control_up"
} >"$tmp"
chmod 644 "$tmp"
mv "$tmp" "$out"
trap - EXIT
