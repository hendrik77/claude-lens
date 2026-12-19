#!/usr/bin/env bash
# claude-lens stats: summaries, --json, enable/disable (ADR-0008).
# Goldens live in tests/stats/expected/ (LENS_UPDATE_EXPECTED=1 rewrites them).

# 2023-11-14 12:00:00 UTC
S_NOW=1699963200

_c_setup() {
  T=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || exit 1
  trap 'rm -rf "$T"' EXIT
  export CLAUDE_LENS_DIR="$T/lens" TZ=UTC CLAUDE_LENS_NOW=$S_NOW HOME="$T/home"
  mkdir -p "$CLAUDE_LENS_DIR/stats" "$HOME"
}

# Session "a" runs across midnight (cost 100 on the 13th, 250 on the 14th);
# session "b" runs concurrently on the 14th.
_c_fixture() {
  cat >"$CLAUDE_LENS_DIR/stats/2023-11-13.jsonl" <<'J'
{"v":1,"ts":1699900000,"ev":"session_start","sid":"a","src":"startup"}
{"v":1,"ts":1699900010,"ev":"turn_start","sid":"a"}
{"v":1,"ts":1699900020,"ev":"tool","sid":"a","tool":"Bash"}
{"v":1,"ts":1699900030,"ev":"tool","sid":"a","tool":"Read"}
{"v":1,"ts":1699900040,"ev":"turn_end","sid":"a","dur_s":30,"cost_x100":100}
not json at all
J
  cat >"$CLAUDE_LENS_DIR/stats/2023-11-14.jsonl" <<'J'
{"v":1,"ts":1699921000,"ev":"turn_start","sid":"a"}
{"v":1,"ts":1699921005,"ev":"tool","sid":"a","tool":"Bash"}
{"v":1,"ts":1699921006,"ev":"tool_fail","sid":"a","tool":"Bash"}
{"v":1,"ts":1699921010,"ev":"compact","sid":"a"}
{"v":1,"ts":1699921200,"ev":"turn_end","sid":"a","dur_s":200,"cost_x100":250}
{"v":1,"ts":1699950000,"ev":"session_start","sid":"b","src":"startup"}
{"v":1,"ts":1699950010,"ev":"turn_start","sid":"b"}
{"v":1,"ts":1699950020,"ev":"tool","sid":"b","tool":"Edit"}
{"v":1,"ts":1699950021,"ev":"tool","sid":"b","tool":"Bash"}
{"v":1,"ts":1699950090,"ev":"turn_end","sid":"b","dur_s":80,"cost_x100":80}
{"v":1,"ts":1699950100,"ev":"session_end","sid":"b","cost_x100":80}
J
}

_run_stats() { OUT=$("$TEST_BASH" "$ROOT/bin/claude-lens-stats" "$@" 2>"$T/err"); RC=$?; ERR=$(cat "$T/err"); }

_golden() {
  local f="$ROOT/tests/stats/expected/$1"
  if [ -n "${LENS_UPDATE_EXPECTED:-}" ]; then printf '%s\n' "$OUT" >"$f"; fi
  assert_file_exists "$f" "missing expected file (LENS_UPDATE_EXPECTED=1 to create)"
  assert_eq "$(cat "$f")" "$OUT"
}

test_today_summary_golden() {
  _c_setup; _c_fixture
  _run_stats today
  assert_status 0 "$RC"
  assert_empty "$ERR"
  _golden today
}

test_default_range_is_today() {
  _c_setup; _c_fixture
  _run_stats
  local a=$OUT
  _run_stats today
  assert_eq "$OUT" "$a"
}

test_yesterday_summary_golden() {
  _c_setup; _c_fixture
  _run_stats yesterday
  _golden yesterday
}

test_week_summary_golden_counts_midnight_cost_once() {
  _c_setup; _c_fixture
  _run_stats week
  _golden week
  assert_contains "$OUT" "Cost            \$3.30"
}

test_explicit_date() {
  _c_setup; _c_fixture
  _run_stats 2023-11-13
  assert_contains "$OUT" "Cost            \$1.00"
  assert_contains "$OUT" 'Sessions        1'
}

test_json_schema() {
  _c_setup; _c_fixture
  _run_stats today --json
  assert_status 0 "$RC"
  assert_eq '["active_s","avg_turn_s","by_day","compactions","cost_usd","cost_x100","failures","longest_turn_s","range","sessions","tool_calls","turns","v"]' \
    "$(printf '%s' "$OUT" | jq -c 'keys')"
  assert_eq '{"v":1,"range":{"name":"today","from":"2023-11-14","to":"2023-11-14"},"sessions":2,"turns":2,"tool_calls":{"total":3,"top":[{"tool":"Bash","count":2},{"tool":"Edit","count":1}]},"failures":1,"compactions":1,"active_s":280,"avg_turn_s":140,"longest_turn_s":200,"cost_x100":230,"cost_usd":2.3}' \
    "$(printf '%s' "$OUT" | jq -c 'del(.by_day)')"
  assert_eq '[{"day":"2023-11-14","sessions":2,"turns":2,"cost_x100":230}]' "$(printf '%s' "$OUT" | jq -c .by_day)"
}

test_top_five_tools_only() {
  _c_setup
  local i
  for i in 1 2 3 4 5 6 7; do
    printf '{"v":1,"ts":%s,"ev":"tool","sid":"a","tool":"T%s"}\n' "$S_NOW" "$i"
  done >"$CLAUDE_LENS_DIR/stats/2023-11-14.jsonl"
  _run_stats today --json
  assert_eq "5" "$(printf '%s' "$OUT" | jq '.tool_calls.top | length')"
  assert_eq "7" "$(printf '%s' "$OUT" | jq '.tool_calls.total')"
}

test_timezone_decides_the_day() {
  _c_setup; _c_fixture
  # 12:00 UTC is already the 15th in Auckland, so "today" has no data
  TZ=Pacific/Auckland _run_stats today --json
  assert_eq '"2023-11-15"' "$(printf '%s' "$OUT" | jq -c .range.from)"
  assert_eq "0" "$(printf '%s' "$OUT" | jq .sessions)"
}

test_empty_day_prints_zeros_without_error() {
  _c_setup
  _run_stats today
  assert_status 0 "$RC"
  assert_contains "$OUT" 'Sessions        0'
  assert_contains "$OUT" 'Avg turn        -'
}

test_no_color_has_no_escapes() {
  _c_setup; _c_fixture
  NO_COLOR=1 _run_stats today
  assert_not_contains "$OUT" "$(printf '\033')"
}

test_bad_argument_is_usage_error() {
  _c_setup
  _run_stats nonsense
  assert_status 2 "$RC"
}

test_off_state_message() {
  _c_setup
  rmdir "$CLAUDE_LENS_DIR/stats"
  _run_stats
  assert_status 0 "$RC"
  assert_contains "$OUT" "claude-lens stats --enable"
}

test_enable_disable_purge() {
  _c_setup; _c_fixture
  rm -r "$CLAUDE_LENS_DIR/stats"
  _run_stats --enable
  assert_status 0 "$RC"
  [ -d "$CLAUDE_LENS_DIR/stats" ] || fail "stats dir not created"
  : >"$CLAUDE_LENS_DIR/stats/2023-11-14.jsonl"
  _run_stats --disable
  [ ! -d "$CLAUDE_LENS_DIR/stats" ] || fail "stats dir still there"
  assert_file_exists "$CLAUDE_LENS_DIR/stats.off/2023-11-14.jsonl"
  _run_stats --enable
  assert_file_exists "$CLAUDE_LENS_DIR/stats/2023-11-14.jsonl"
  _run_stats --disable --purge
  [ ! -e "$CLAUDE_LENS_DIR/stats" ] && [ ! -e "$CLAUDE_LENS_DIR/stats.off" ] || fail "logs not deleted"
}

test_history_readable_while_disabled() {
  _c_setup; _c_fixture
  mv "$CLAUDE_LENS_DIR/stats" "$CLAUDE_LENS_DIR/stats.off"
  _run_stats yesterday
  assert_contains "$OUT" "Cost            \$1.00"
}

test_dispatcher_runs_stats() {
  _c_setup; _c_fixture
  OUT=$("$TEST_BASH" "$ROOT/bin/claude-lens" stats today --json)
  assert_eq "2" "$(printf '%s' "$OUT" | jq .sessions)"
}

test_disable_merges_into_existing_stats_off() {
  _c_setup
  mkdir -p "$CLAUDE_LENS_DIR/stats.off"
  echo old >"$CLAUDE_LENS_DIR/stats.off/2023-11-13.jsonl"
  echo keep >"$CLAUDE_LENS_DIR/stats.off/2023-11-12.jsonl"
  echo new >"$CLAUDE_LENS_DIR/stats/2023-11-13.jsonl"
  echo new2 >"$CLAUDE_LENS_DIR/stats/2023-11-14.jsonl"
  _run_stats --disable
  assert_status 0 "$RC"
  [ ! -d "$CLAUDE_LENS_DIR/stats" ] || fail "stats dir still there"
  assert_eq "old" "$(cat "$CLAUDE_LENS_DIR/stats.off/2023-11-13.jsonl")"
  assert_eq "keep" "$(cat "$CLAUDE_LENS_DIR/stats.off/2023-11-12.jsonl")"
  assert_eq "new2" "$(cat "$CLAUDE_LENS_DIR/stats.off/2023-11-14.jsonl")"
  assert_eq "new" "$(cat "$CLAUDE_LENS_DIR/stats.off/2023-11-13.jsonl.1")"
}

test_enable_disable_reject_other_arguments() {
  _c_setup
  _run_stats --enable today
  assert_status 2 "$RC"
  _run_stats --disable --json
  assert_status 2 "$RC"
  _run_stats --enable 2023-11-13
  assert_status 2 "$RC"
  [ -d "$CLAUDE_LENS_DIR/stats" ] || fail "stats dir changed"
}
