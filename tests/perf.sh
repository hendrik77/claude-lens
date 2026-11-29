#!/usr/bin/env bash
# Perf comparison: ms per render of the v1.0 script and the current one.
#
#   tests/perf.sh [N] [--assert FACTOR]
#
# N renders per scenario (default 20, per batch). Prints a table and the speed-up per
# scenario. With --assert FACTOR the exit status is 1 if any speed-up is
# below FACTOR; without it the script only reports (CI runs it that way).
# The v1.0 script comes from the git tag v1.0, else from commit e7d3f20.
# Needs bash 3.2+, jq, git. No awk, no GNU-only flags.

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)

N=20
ASSERT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --assert)
      # FACTOR like 2 or 1.5 -> hundredths
      case "$2" in
        *.*) f=${2#*.}00; ASSERT=$(( 10#${2%%.*} * 100 + 10#${f:0:2} )) ;;
        *)   ASSERT=$(( 10#$2 * 100 )) ;;
      esac
      shift ;;
    -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *[!0-9]*|"") echo "perf.sh: bad argument $1" >&2; exit 2 ;;
    *) N=$1 ;;
  esac
  shift
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || exit 2
trap 'rm -rf "$WORK"' EXIT

OLD="$WORK/statusline-v1.0.sh"
if ! git -C "$ROOT" show v1.0:statusline-command.sh >"$OLD" 2>/dev/null &&
   ! git -C "$ROOT" show e7d3f20:statusline-command.sh >"$OLD" 2>/dev/null; then
  echo "perf.sh: cannot read v1.0 (need the v1.0 tag or commit e7d3f20; fetch tags)" >&2
  exit 2
fi
NEW="$ROOT/statusline-command.sh"

mkdir -p "$WORK/home/.claude" "$WORK/lens"
sed "s|@HOME@|$WORK/home|g" "$HERE/fixtures/payloads/full-subscriber.json" |
  sed "s|\"cwd\": \"[^\"]*\"|\"cwd\": \"$ROOT\"|" >"$WORK/payload.json"

BASH_BIN=${TEST_BASH:-bash}
ALL="user_host workspace git model tokens context_bar cost session_id rate_limit badges duration api_time lines version"

# time_runs SCRIPT -> TOTAL_MS for N renders: one warm-up batch, then the
# median of 5 timed batches
time_runs() {
  local list="" sorted
  _time_batch "$1"
  for _ in 1 2 3 4 5; do _time_batch "$1"; list="$list $TOTAL_MS"; done
  sorted=$(printf '%s\n' "$list" | tr ' ' '\n' | sed '/^$/d' | sort -n)
  TOTAL_MS=$(printf '%s\n' "$sorted" | sed -n 3p)
}

_time_batch() {
  local t i
  TIMEFORMAT=%3R
  t=$( { time {
    for ((i = 0; i < N; i++)); do
      env -i PATH="$PATH" HOME="$WORK/home" CLAUDE_LENS_DIR="$WORK/lens" TZ=UTC LC_ALL=C \
        USER=user HOSTNAME=host COLUMNS="$COLS" CLAUDE_LENS_WIDTH="$COLS" \
        "$BASH_BIN" "$1" <"$WORK/payload.json" >/dev/null 2>&1
    done
  }; } 2>&1 )
  t=${t//[!0-9.]/}
  TOTAL_MS=$(( 10#${t%.*} * 1000 + 10#${t#*.} ))
}

# scenario NAME MODULES COLUMNS [SECOND_LINE_BREAK]
scenario() {
  local name=$1 mods=$2 old_ms new_ms
  COLS=$3
  printf 'MODULES="%s"\nSECOND_LINE_BREAK=%s\n' "$mods" "${4:-0}" >"$WORK/home/.claude/statusline.conf"
  time_runs "$OLD"; old_ms=$TOTAL_MS
  time_runs "$NEW"; new_ms=$TOTAL_MS
  local o10=$(( old_ms * 10 / N )) n10=$(( new_ms * 10 / N )) x100=0
  [ "$new_ms" -gt 0 ] && x100=$(( old_ms * 100 / new_ms ))
  printf '%-34s %8s %8s   %2d.%02dx\n' "$name" \
    "$(( o10 / 10 )).$(( o10 % 10 ))" "$(( n10 / 10 )).$(( n10 % 10 ))" "$(( x100 / 100 ))" "$(( x100 % 100 ))"
  if [ -n "$ASSERT" ] && [ "$x100" -lt "$ASSERT" ]; then FAILED=1; fi
}

FAILED=0
printf 'bash %s, jq %s, N=%s\n' "$BASH_VERSION" "$(jq --version)" "$N"
printf '%-34s %8s %8s   %s\n' scenario "v1.0 ms" "now ms" speedup
scenario "3 modules (default)" "user_host workspace tokens" 200
scenario "14 modules, wide" "$ALL" 400
scenario "14 modules, narrow (compact)" "$ALL" 60
scenario "14 modules, narrow, two lines" "$ALL" 60 4
exit "$FAILED"
