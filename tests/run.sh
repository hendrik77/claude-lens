#!/usr/bin/env bash
# claude-lens test runner. Zero dependencies, runs on bash 3.2.
#
#   tests/run.sh [--update] [--bash PATH] [--suite unit|installer|cli|stats|golden|all] [FILTER]
#
#   --update     rewrite expected.* of golden cases from the current output
#                (cases with an xfail marker are never rewritten)
#   --bash PATH  bash used to run the script under test (default: $TEST_BASH,
#                else "bash"). Scripts are always run as "$TEST_BASH script".
#   FILTER       only run tests whose name contains this text
#
# Environment for tests of the harness itself: LENS_SCRIPT (script under
# test), and the --golden-dir option.

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)

UPDATE=0
FILTER=""
SUITE=all
TEST_BASH="${TEST_BASH:-bash}"
GOLDEN_DIR="$HERE/golden"

usage() {
  sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
  case "$1" in
    --update) UPDATE=1 ;;
    --bash)
      [ $# -ge 2 ] || { echo "run.sh: --bash needs a path" >&2; exit 2; }
      TEST_BASH=$2; shift ;;
    --suite)
      [ $# -ge 2 ] || { echo "run.sh: --suite needs a value" >&2; exit 2; }
      SUITE=$2; shift ;;
    --golden-dir)
      [ $# -ge 2 ] || { echo "run.sh: --golden-dir needs a path" >&2; exit 2; }
      GOLDEN_DIR=$2; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "run.sh: unknown option $1" >&2; exit 2 ;;
    *) FILTER=$1 ;;
  esac
  shift
done

# Resolve to an absolute path: `env -i` may not search the new PATH everywhere.
case "$TEST_BASH" in
  */*) ;;
  *) TEST_BASH=$(command -v "$TEST_BASH") || { echo "run.sh: bash not found" >&2; exit 2; } ;;
esac
export ROOT TEST_BASH

export GOLDEN_STUBS="$HERE/stubs"
export GOLDEN_FIXTURES="$HERE/fixtures"
export GOLDEN_SCRIPT="${LENS_SCRIPT:-$ROOT/statusline-command.sh}"

# shellcheck source=lib/golden.sh
. "$HERE/lib/golden.sh"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || exit 2
trap 'rm -rf "$WORK"' EXIT

N_PASS=0 N_FAIL=0 N_XFAIL=0 N_XPASS=0 N_SKIP=0 N_UPD=0
FAILED=""

matches() {
  [ -z "$FILTER" ] && return 0
  case "$1" in *"$FILTER"*) return 0 ;; esac
  return 1
}

# result STATUS NAME [DETAIL...]
result() {
  local st="$1" name="$2"
  shift 2
  case "$st" in
    ok)    N_PASS=$((N_PASS + 1)); printf 'ok  %s\n' "$name" ;;
    FAIL)  N_FAIL=$((N_FAIL + 1)); FAILED="$FAILED $name"; printf 'FAIL %s\n' "$name" ;;
    xfail) N_XFAIL=$((N_XFAIL + 1)); printf 'xfail %s\n' "$name" ;;
    XPASS) N_XPASS=$((N_XPASS + 1)); FAILED="$FAILED $name"; printf 'XPASS %s\n' "$name" ;;
    skip)  N_SKIP=$((N_SKIP + 1)); printf 'skip %s\n' "$name" ;;
  esac
  local line
  for line in "$@"; do printf '     %s\n' "$line"; done
}

# ── unit tests ─────────────────────────────────────────────────────────────
# run_unit [DIR]   runs tests/DIR/test_*.sh (default: unit); names start with DIR/
run_unit() {
  local f fn name out rc base sub=${1:-unit}
  for f in "$HERE/$sub"/test_*.sh; do
    [ -e "$f" ] || continue
    base=$(basename "$f")
    for fn in $("$TEST_BASH" "$HERE/lib/unit.sh" --list "$f" 2>/dev/null); do
      name="$sub/$base::$fn"
      matches "$name" || continue
      out=$("$TEST_BASH" "$HERE/lib/unit.sh" "$f" "$fn" 2>&1)
      rc=$?
      if [ "$rc" -eq 0 ]; then
        result ok "$name"
      else
        result FAIL "$name" "exit status $rc" "$out"
      fi
    done
  done
}

# ── golden cases ───────────────────────────────────────────────────────────
run_golden() {
  local dir name mode rc_all reason xf skipped
  local details=()
  for dir in "$GOLDEN_DIR"/*/; do
    [ -d "$dir" ] || continue
    dir=${dir%/}
    name="golden/$(basename "$dir")"
    matches "$name" || continue
    xf=0; reason=""
    if [ -f "$dir/xfail" ]; then
      xf=1; read -r reason <"$dir/xfail"
    fi
    details=(); skipped=0
    for mode in ansi plain; do
      golden_exec "$dir" "$mode" "$WORK/out.$mode" "$WORK/err.$mode"
      rc_all=$?
      if [ "$rc_all" -eq 3 ]; then skipped=1; break; fi
      if [ "$rc_all" -ne 0 ]; then details+=("harness error $rc_all"); continue; fi
      if [ "$mode" = "ansi" ]; then
        golden_encode "$WORK/out.$mode" >"$WORK/act.$mode"
      else
        { cat "$WORK/out.$mode"; printf '\n'; } >"$WORK/act.$mode"
      fi
      if [ "$GOLDEN_RC" -ne 0 ]; then details+=("$mode: exit status $GOLDEN_RC"); fi
      if [ -s "$WORK/err.$mode" ]; then
        details+=("$mode: stderr not empty: $(head -c 200 "$WORK/err.$mode" | tr '\n' ' ')")
      fi
      # never record output of a run that failed or was noisy
      if [ "$UPDATE" -eq 1 ] && [ "$xf" -eq 0 ] && [ "$GOLDEN_RC" -eq 0 ] && [ ! -s "$WORK/err.$mode" ]; then
        cp "$WORK/act.$mode" "$dir/expected.$mode"
        N_UPD=$((N_UPD + 1))
      fi
      if [ ! -f "$dir/expected.$mode" ]; then
        details+=("$mode: expected.$mode missing (run with --update)")
      elif ! cmp -s "$dir/expected.$mode" "$WORK/act.$mode"; then
        details+=("$mode: output differs")
        if [ "$xf" -eq 0 ]; then
          details+=("$(diff -u "$dir/expected.$mode" "$WORK/act.$mode" | sed -n '3,14p')")
        fi
      fi
    done
    if [ "$skipped" -eq 1 ]; then
      result skip "$name" "locale not installed"
      continue
    fi
    if [ "${#details[@]}" -eq 0 ]; then
      if [ "$xf" -eq 1 ]; then
        result XPASS "$name" "passes now; delete $(basename "$dir")/xfail ($reason)"
      else
        result ok "$name"
      fi
    else
      if [ "$xf" -eq 1 ]; then
        result xfail "$name" "known bug: $reason"
      else
        result FAIL "$name" "${details[@]}"
      fi
    fi
  done
}

printf 'bash running tests: %s\n' "$BASH_VERSION"
# shellcheck disable=SC2016  # $BASH_VERSION must expand in the child shell
UNDER_TEST=$("$TEST_BASH" -c 'printf %s "$BASH_VERSION"')
printf 'bash under test:    %s (%s)\n' "$UNDER_TEST" "$TEST_BASH"

case "$SUITE" in unit|all) run_unit unit ;; esac
case "$SUITE" in installer|all) run_unit installer ;; esac
case "$SUITE" in cli|all) run_unit cli ;; esac
case "$SUITE" in stats|all) run_unit stats ;; esac
case "$SUITE" in golden|all) run_golden ;; esac

printf '\n%d passed, %d failed, %d xfail, %d xpass, %d skipped' \
  "$N_PASS" "$N_FAIL" "$N_XFAIL" "$N_XPASS" "$N_SKIP"
[ "$UPDATE" -eq 1 ] && printf ', %d expected files written' "$N_UPD"
printf '\n'
[ -n "$FAILED" ] && printf 'failed:%s\n' "$FAILED"
if [ $((N_PASS + N_FAIL + N_XFAIL + N_XPASS + N_UPD)) -eq 0 ]; then
  echo 'no tests ran (bad filter?)' >&2
  exit 1
fi
[ $((N_FAIL + N_XPASS)) -eq 0 ]
