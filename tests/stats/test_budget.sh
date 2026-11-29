#!/usr/bin/env bash
# shellcheck disable=SC2016
# T9b: stats/today.sum (written by the hook) and usage COST_SCOPE=day with a
# daily budget (read by the status line).

# 2023-11-14 22:13:20 UTC
_b_setup() {
  H=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || exit 1
  trap 'rm -rf "$H"' EXIT
  mkdir -p "$H/home/.claude" "$H/lens/stats"
  export CLAUDE_LENS_DIR="$H/lens" TZ=UTC HOME="$H/home"
}

# _hk TS SID COST  : a Stop-like event for SID with cost snapshot COST (x100)
_hk() {
  printf '%s 0 0 0\n' "$3" >"$CLAUDE_LENS_DIR/$2.cost"
  CLAUDE_LENS_NOW="$1" "$TEST_BASH" "$ROOT/lens-hook.sh" <<<"{\"session_id\":\"$2\",\"hook_event_name\":\"PreToolUse\",\"tool_name\":\"X\"}"
}

_sum() { cat "$CLAUDE_LENS_DIR/stats/today.sum" 2>/dev/null; }

# _rc CONF: like _r, with colour (NO_COLOR empty)
_rc() { NC='' _r "$@"; }

# _r CONF [NOW] : render the usage module with a session-cost payload of $1.68
_r() {
  printf '%s\n' "$1" >"$H/home/.claude/statusline.conf"
  env -i PATH="$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" TZ=UTC LC_ALL=C \
    USER=user HOSTNAME=host.example CLAUDE_LENS_NOW="${2:-1700000000}" NO_COLOR="${NC-1}" COLUMNS=300 \
    "$TEST_BASH" "$ROOT/statusline-command.sh" \
    <<<'{"session_id":"s1","cost":{"total_cost_usd":1.68}}' 2>"$H/err"
}

test_hook_writes_day_sum_over_sessions() {
  _b_setup
  _hk 1700000000 a 100
  _hk 1700000010 b 50
  _hk 1700000020 a 250
  assert_eq "2023-11-14 300 1700000020 b=50 a=250" "$(_sum)"
}

test_hook_day_sum_splits_session_across_midnight() {
  _b_setup
  # 2023-11-14 23:59:00 UTC then 2023-11-15 00:01:00 UTC
  _hk 1700006340 a 100
  assert_eq "2023-11-14 100 1700006340 a=100" "$(_sum)"
  _hk 1700006460 a 250
  assert_eq "2023-11-15 150 1700006460 a=150" "$(_sum)"
}

test_no_day_sum_when_stats_off() {
  _b_setup
  rmdir "$CLAUDE_LENS_DIR/stats"
  _hk 1700000000 a 100
  [ ! -e "$CLAUDE_LENS_DIR/stats" ] || fail "stats created"
}

test_scope_session_is_default_and_unchanged() {
  _b_setup
  _hk 1700000000 a 100
  assert_eq "~\$1.68" "$(_r 'MODULES=usage')"
  assert_eq "~\$1.68" "$(_r 'MODULES=usage
COST_SCOPE=session
COST_DAILY_BUDGET=10')"
}

test_scope_day_shows_day_total() {
  _b_setup
  _hk 1700000000 a 100
  _hk 1700000001 b 130
  assert_eq "~\$2.30 today" "$(_r 'MODULES=usage
COST_SCOPE=day')"
}

test_cost_module_ignores_scope() {
  _b_setup
  _hk 1700000000 a 500
  assert_eq "~\$1.68" "$(_r 'MODULES=cost
COST_SCOPE=day')"
}

test_scope_day_falls_back_when_stale_or_off() {
  _b_setup
  _hk 1700000000 a 500
  # a day later the file is from another day
  assert_eq "~\$1.68" "$(_r 'MODULES=usage
COST_SCOPE=day' 1700090000)"
  rm "$CLAUDE_LENS_DIR/stats/today.sum"
  assert_eq "~\$1.68" "$(_r 'MODULES=usage
COST_SCOPE=day')"
  printf 'garbage\n' >"$CLAUDE_LENS_DIR/stats/today.sum"
  assert_eq "~\$1.68" "$(_r 'MODULES=usage
COST_SCOPE=day')"
}

test_budget_thresholds_paint_ok_warn_crit() {
  _b_setup
  local conf='MODULES=usage
COST_SCOPE=day
COST_DAILY_BUDGET=10
COLOR_OK=green
COLOR_WARN=yellow
COLOR_CRIT=red'
  local out
  _hk 1700000000 a 700
  out=$(_rc "$conf")
  assert_contains "$out" "$(printf '\033[32m')"
  _hk 1700000001 a 800
  out=$(_rc "$conf")
  assert_contains "$out" "$(printf '\033[33m')"
  _hk 1700000002 a 1000
  out=$(_rc "$conf")
  assert_contains "$out" "$(printf '\033[31m')"
  # custom percentages: crit at 90 -> 8.00 of 10 is CRIT
  _hk 1700000003 a 800
  out=$(_rc "$conf
COST_BUDGET_WARN=50
COST_BUDGET_CRIT=75")
  assert_contains "$out" "$(printf '\033[31m')"
}

test_invalid_budget_is_ignored() {
  _b_setup
  _hk 1700000000 a 5000
  local conf='MODULES=usage
COST_SCOPE=day
COLOR_OK=green
COLOR_WARN=yellow
COLOR_CRIT=red
COLOR_COST=cyan'
  assert_contains "$(_rc "$conf
COST_DAILY_BUDGET=abc")" "$(printf '\033[36m')"
}

test_budget_keys_are_not_allowed_in_project_files() {
  local k
  for k in COST_SCOPE COST_DAILY_BUDGET COST_BUDGET_WARN COST_BUDGET_CRIT; do
    grep -q "CONF_SCHEMA+=\$'$k|[a-z:,]*|0\\\\n'" "$ROOT/statusline-command.sh" || fail "$k is not project_ok=0"
  done
}

test_negative_or_garbled_day_total_falls_back() {
  _b_setup
  local t
  for t in -500 12x 1234567890123456; do
    printf '2023-11-14 %s 1700000000 a=1\n' "$t" >"$CLAUDE_LENS_DIR/stats/today.sum"
    assert_eq "~\$1.68" "$(_r 'MODULES=usage
COST_SCOPE=day')" "total $t"
  done
}

test_huge_now_does_not_blank_the_status_line() {
  _b_setup
  local out
  out=$(_r 'MODULES=usage' 99999999999999999999)
  assert_contains "$out" "1.68"
}
