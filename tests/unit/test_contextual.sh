#!/usr/bin/env bash
# shellcheck disable=SC2016
# Contextual visibility (T8): <MOD>_SHOW_AT thresholds, the alerts and cache modules.

PAYLOAD="$ROOT/tests/fixtures/payloads/full-subscriber.json"
SID=0a1b2c3d-4e5f-6789-abcd-ef0123456789
NOW=1700000000

_c_setup() {
  H=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || exit 1
  trap 'rm -rf "$H"' EXIT
  mkdir -p "$H/home/.claude" "$H/lens"
}

# _r CONF [JQ_FILTER [STATE_JSON [ENV...]]] -- plain render, width 300
_r() {
  local conf=$1 filter=${2:-.} state=${3:-}
  printf '%s\n' "$conf" >"$H/home/.claude/statusline.conf"
  rm -f "$H/lens/$SID.json"
  [[ -n "$state" ]] && printf '%s\n' "$state" >"$H/lens/$SID.json"
  jq -c "$filter" "$PAYLOAD" >"$H/payload.json"
  env -i PATH="$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" TZ=UTC LC_ALL=C \
    USER=user HOSTNAME=host.example CLAUDE_LENS_NOW=$NOW NO_COLOR=1 COLUMNS=300 \
    "$TEST_BASH" "$ROOT/statusline-command.sh" <"$H/payload.json" 2>"$H/err"
}

WORKING='{"turn_started_at":1699999900,"turn_ended_at":1699999800}'   # 100s
IDLE='{"turn_started_at":1699999800,"turn_ended_at":1699999900}'

# ── default: everything shown ──
test_default_always_shown() {
  _c_setup
  assert_eq "▓▓░░░░░░ 23% | ~\$1.68 | 45k/200k tokens" "$(_r 'MODULES="context_bar cost tokens"')"
}

# ── context_bar / tokens (integer %, edge inclusive) ──
test_context_bar_edges() {
  _c_setup
  assert_contains "$(_r 'MODULES="context_bar"
CONTEXT_BAR_SHOW_AT=23')" "23%"
  assert_empty "$(_r 'MODULES="context_bar"
CONTEXT_BAR_SHOW_AT=24')"
  assert_contains "$(_r 'MODULES="context_bar"
CONTEXT_BAR_SHOW_AT=22')" "23%"
  assert_contains "$(_r 'MODULES="context_bar"
CONTEXT_BAR_SHOW_AT=0')" "23%"
}
test_tokens_edges() {
  _c_setup
  assert_contains "$(_r 'MODULES="tokens"
TOKENS_SHOW_AT=23')" "tokens"
  assert_empty "$(_r 'MODULES="tokens"
TOKENS_SHOW_AT=24')"
}
test_hidden_module_leaves_no_separator() {
  _c_setup
  assert_eq "user@host" "$(_r 'MODULES="user_host tokens"
TOKENS_SHOW_AT=50')"
  assert_eq "user@host" "$(_r 'MODULES="tokens user_host"
TOKENS_SHOW_AT=50')"
}
test_invalid_show_at_means_always() {
  _c_setup
  assert_contains "$(_r 'MODULES="context_bar"
CONTEXT_BAR_SHOW_AT=abc')" "23%"
}

# ── rate_limit: the displayed window (default seven_day: 41.237) ──
test_rate_limit_edges() {
  _c_setup
  assert_contains "$(_r 'MODULES="rate_limit"
RATE_LIMIT_SHOW_AT=41')" "41.24%"
  assert_empty "$(_r 'MODULES="rate_limit"
RATE_LIMIT_SHOW_AT=42')"
  assert_contains "$(_r 'MODULES="rate_limit"
RATE_LIMIT_WINDOW=five_hour
RATE_LIMIT_SHOW_AT=83')" "83.50%"
  assert_empty "$(_r 'MODULES="rate_limit"
RATE_LIMIT_WINDOW=five_hour
RATE_LIMIT_SHOW_AT=84')"
}

# ── cost (USD decimal, compared as cents) ──
test_cost_edges() {
  _c_setup
  assert_contains "$(_r 'MODULES="cost"
COST_SHOW_AT=1.68')" "1.68"
  assert_contains "$(_r 'MODULES="cost"
COST_SHOW_AT=1.5')" "1.68"
  assert_empty "$(_r 'MODULES="cost"
COST_SHOW_AT=1.69')"
  assert_empty "$(_r 'MODULES="cost"
COST_SHOW_AT=2')"
  assert_contains "$(_r 'MODULES="cost"
COST_SHOW_AT=.5')" "1.68"
  assert_contains "$(_r 'MODULES="cost"
COST_SHOW_AT=1')" "1.68"
}

# ── last_turn: shown only while a turn has run >= N seconds ──
test_last_turn_show_at() {
  _c_setup
  assert_contains "$(_r 'MODULES="last_turn"
LAST_TURN_SHOW_AT=100' . "$WORKING")" "turn 1m"
  assert_empty "$(_r 'MODULES="last_turn"
LAST_TURN_SHOW_AT=101' . "$WORKING")"
  assert_contains "$(_r 'MODULES="last_turn"
LAST_TURN_SHOW_AT=30' . "$WORKING")" "turn 1m"
}
test_last_turn_idle_hidden_when_threshold_set() {
  _c_setup
  assert_empty "$(_r 'MODULES="last_turn"
LAST_TURN_SHOW_AT=1' . "$IDLE")"
  assert_contains "$(_r 'MODULES="last_turn"' . "$IDLE")" "last turn 1m ago"
  assert_contains "$(_r 'MODULES="last_turn"
LAST_TURN_SHOW_AT=0' . "$IDLE")" "last turn 1m ago"
}
test_last_turn_no_state_hidden() {
  _c_setup
  assert_empty "$(_r 'MODULES="last_turn"
LAST_TURN_SHOW_AT=5')"
}
test_last_turn_time_moves_with_now() {
  _c_setup
  NOW=1699999960
  assert_empty "$(_r 'MODULES="last_turn"
LAST_TURN_SHOW_AT=100' . "$WORKING")"
  NOW=1700000100
  assert_contains "$(_r 'MODULES="last_turn"
LAST_TURN_SHOW_AT=100' . "$WORKING")" "turn 3m"
}

# ── alerts ──
test_alerts_default_triggers() {
  _c_setup
  # ctx 23 (<70), turn 100s (<120), 5h 83.5 (>=80), no cache data
  assert_eq "5h 84%" "$(_r 'MODULES="alerts"' . "$WORKING")"
}
test_alerts_all() {
  _c_setup
  assert_eq "ctx 85% · turn 4m · 5h 91% · cache 40s" "$(_r 'MODULES="alerts"' \
    '.context_window.used_percentage=85 | .rate_limits.five_hour.used_percentage=91
     | .prompt_cache={"warm":true,"expires_at":1700000040}' \
    '{"turn_started_at":1699999760,"turn_ended_at":1699999000}')"
}
test_alerts_none_hides_without_separator() {
  _c_setup
  assert_eq "user@host" "$(_r 'MODULES="user_host alerts"' '.rate_limits.five_hour.used_percentage=10')"
  assert_eq "user@host" "$(_r 'MODULES="alerts user_host"' '.rate_limits.five_hour.used_percentage=10')"
}
test_alerts_edges() {
  _c_setup
  local f='.rate_limits.five_hour.used_percentage=10|.rate_limits.seven_day.used_percentage=10|'
  assert_eq "ctx 70%" "$(_r 'MODULES="alerts"' "$f .context_window.used_percentage=70")"
  assert_empty "$(_r 'MODULES="alerts"' "$f .context_window.used_percentage=69")"
  assert_eq "turn 2m" "$(_r 'MODULES="alerts"' "$f ." '{"turn_started_at":1699999880,"turn_ended_at":0}')"
  assert_empty "$(_r 'MODULES="alerts"' "$f ." '{"turn_started_at":1699999881,"turn_ended_at":0}')"
  assert_eq "7d 80%" "$(_r 'MODULES="alerts"' '.rate_limits.five_hour.used_percentage=10|.rate_limits.seven_day.used_percentage=80')"
  assert_empty "$(_r 'MODULES="alerts"' '.rate_limits.five_hour.used_percentage=10|.rate_limits.seven_day.used_percentage=79')"
  assert_eq "cache 1m" "$(_r 'MODULES="alerts"' "$f .prompt_cache.warm=true|.prompt_cache.expires_at=1700000060")"
  assert_empty "$(_r 'MODULES="alerts"' "$f .prompt_cache.warm=true|.prompt_cache.expires_at=1700000061")"
}
test_alerts_idle_turn_not_alerted() {
  _c_setup
  assert_empty "$(_r 'MODULES="alerts"' '.rate_limits.five_hour.used_percentage=10' '{"turn_started_at":1000,"turn_ended_at":2000}')"
}
test_alerts_max_of_windows() {
  _c_setup
  assert_eq "5h 84%" "$(_r 'MODULES="alerts"')"
  assert_eq "7d 90%" "$(_r 'MODULES="alerts"' '.rate_limits.seven_day.used_percentage=90')"
}
test_alerts_cache_cold_or_expired_not_alerted() {
  _c_setup
  local f='.rate_limits.five_hour.used_percentage=10|.rate_limits.seven_day.used_percentage=10|'
  assert_empty "$(_r 'MODULES="alerts"' "$f .prompt_cache.warm=false|.prompt_cache.expires_at=1700000030")"
  assert_empty "$(_r 'MODULES="alerts"' "$f .prompt_cache.warm=true|.prompt_cache.expires_at=1699999999")"
}
test_alerts_custom_thresholds_and_off() {
  _c_setup
  local f='.rate_limits.five_hour.used_percentage=10|.rate_limits.seven_day.used_percentage=10|'
  assert_eq "ctx 23%" "$(_r 'MODULES="alerts"
ALERT_CONTEXT=20' "$f .")"
  assert_empty "$(_r 'MODULES="alerts"
ALERT_CONTEXT=0' "$f .context_window.used_percentage=99")"
  assert_eq "cost \$1.68" "$(_r 'MODULES="alerts"
ALERT_COST=1.5' "$f .")"
  assert_empty "$(_r 'MODULES="alerts"
ALERT_COST=1.69' "$f .")"
  assert_empty "$(_r 'MODULES="alerts"' "$f .cost.total_cost_usd=500")"
}
test_alerts_exceeds_200k() {
  _c_setup
  assert_eq ">200k" "$(_r 'MODULES="alerts"' '.rate_limits.five_hour.used_percentage=10|.exceeds_200k_tokens=true')"
}
test_alerts_colours() {
  _c_setup
  local out
  printf '%s\n' 'MODULES="alerts"' >"$H/home/.claude/statusline.conf"
  jq -c '.context_window.used_percentage=95|.rate_limits.five_hour.used_percentage=81' "$PAYLOAD" >"$H/p.json"
  out=$(env -i PATH="$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" TZ=UTC LC_ALL=C \
    CLAUDE_LENS_NOW=$NOW COLUMNS=300 "$TEST_BASH" "$ROOT/statusline-command.sh" <"$H/p.json")
  assert_contains "$out" $'\033[0;31mctx 95%'   # CRIT (>=90)
  assert_contains "$out" $'\033[0;33m5h 81%'    # WARN
  out=$(env -i PATH="$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" TZ=UTC LC_ALL=C \
    NO_COLOR=1 CLAUDE_LENS_NOW=$NOW COLUMNS=300 "$TEST_BASH" "$ROOT/statusline-command.sh" <"$H/p.json")
  assert_eq "ctx 95% · 5h 81%" "$out"
}
test_alerts_crit_configurable() {
  _c_setup
  local out
  printf '%s\n' 'MODULES="alerts"
ALERT_CONTEXT_CRIT=30' >"$H/home/.claude/statusline.conf"
  out=$(env -i PATH="$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" TZ=UTC LC_ALL=C \
    CLAUDE_LENS_NOW=$NOW COLUMNS=300 "$TEST_BASH" "$ROOT/statusline-command.sh" <"$PAYLOAD")
  assert_contains "$out" $'\033[0;33m5h 84%'
  printf '%s\n' 'MODULES="alerts"
ALERT_CONTEXT=10
ALERT_CONTEXT_CRIT=20' >"$H/home/.claude/statusline.conf"
  out=$(env -i PATH="$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" TZ=UTC LC_ALL=C \
    CLAUDE_LENS_NOW=$NOW COLUMNS=300 "$TEST_BASH" "$ROOT/statusline-command.sh" <"$PAYLOAD")
  assert_contains "$out" $'\033[0;31mctx 23%'
}

# ── cache module ──
test_cache_warm() {
  _c_setup
  assert_eq "cache 4m" "$(_r 'MODULES="cache"' '.prompt_cache={"warm":true,"expires_at":1700000250}')"
  assert_eq "cache 40s" "$(_r 'MODULES="cache"' '.prompt_cache={"warm":true,"expires_at":1700000040}')"
}
test_cache_cold() {
  _c_setup
  assert_eq "cache cold" "$(_r 'MODULES="cache"' '.prompt_cache={"warm":false}')"
  assert_eq "cache cold" "$(_r 'MODULES="cache"' '.prompt_cache={"warm":true,"expires_at":1699999999}')"
}
test_cache_absent_hidden() {
  _c_setup
  assert_empty "$(_r 'MODULES="cache"')"
  assert_eq "user@host" "$(_r 'MODULES="user_host cache"')"
}
test_cache_compact() {
  _c_setup
  printf '%s\n' 'MODULES="cache"' >"$H/home/.claude/statusline.conf"
  jq -c '.prompt_cache={"warm":true,"expires_at":1700000250}' "$PAYLOAD" >"$H/p.json"
  assert_eq "c 4m" "$(env -i PATH="$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" LC_ALL=C \
    NO_COLOR=1 CLAUDE_LENS_NOW=$NOW CLAUDE_LENS_WIDTH=3 "$TEST_BASH" "$ROOT/statusline-command.sh" <"$H/p.json")"
}

# ── rate_limit with window both / max (T7 windows) ──
test_rate_limit_show_at_both_and_max() {
  _c_setup
  local f='.rate_limits.five_hour.used_percentage=30|.rate_limits.seven_day.used_percentage=60'
  # both: shown when either window reaches the threshold
  assert_contains "$(_r 'MODULES="rate_limit"
RATE_LIMIT_WINDOW=both
RATE_LIMIT_SHOW_AT=60' "$f")" "60"
  assert_empty "$(_r 'MODULES="rate_limit"
RATE_LIMIT_WINDOW=both
RATE_LIMIT_SHOW_AT=61' "$f")"
  assert_contains "$(_r 'MODULES="rate_limit"
RATE_LIMIT_WINDOW=max
RATE_LIMIT_SHOW_AT=60' "$f")" "60"
  assert_empty "$(_r 'MODULES="rate_limit"
RATE_LIMIT_WINDOW=max
RATE_LIMIT_SHOW_AT=61' "$f")"
  # a single window ignores the other one
  assert_empty "$(_r 'MODULES="rate_limit"
RATE_LIMIT_WINDOW=five_hour
RATE_LIMIT_SHOW_AT=31' "$f")"
}

# ── cache expiry: milliseconds and clock skew ──
test_cache_expires_in_milliseconds() {
  _c_setup
  assert_eq "cache 4m" "$(_r 'MODULES="cache"' '.prompt_cache={"warm":true,"expires_at":1700000250000}')"
}
test_cache_clock_skew_expired_is_cold_not_negative() {
  _c_setup
  assert_eq "cache cold" "$(_r 'MODULES="cache"' '.prompt_cache={"warm":true,"expires_at":1699990000}')"
  assert_eq "cache 0s" "$(_r 'MODULES="cache"' '.prompt_cache={"warm":true,"expires_at":1700000000}')"
}
test_alerts_clock_skew_no_negative() {
  _c_setup
  local f='.rate_limits.five_hour.used_percentage=10|.rate_limits.seven_day.used_percentage=10|'
  assert_empty "$(_r 'MODULES="alerts"' "$f .prompt_cache.warm=true|.prompt_cache.expires_at=1699990000")"
  # turn started "in the future": negative age is never alerted
  assert_empty "$(_r 'MODULES="alerts"' "$f ." '{"turn_started_at":1700009999,"turn_ended_at":0}')"
}

# ── trust: a project file cannot suppress warnings ──
_proj() {   # _proj GLOBAL_CONF PROJECT_CONF -> render
  mkdir -p "$H/proj/.claude"
  printf '%s\n' "$2" >"$H/proj/.claude/statusline.conf"
  _r "PROJECT_CONFIG=1
$1" ".workspace.project_dir=\"$H/proj\"|.context_window.used_percentage=85"
}
test_project_cannot_raise_alert_or_show_at() {
  _c_setup
  assert_contains "$(_proj 'MODULES="alerts"
ALERT_RATE=99' 'ALERT_CONTEXT=95')" "ctx 85%"
  assert_contains "$(_proj 'MODULES="context_bar"' 'CONTEXT_BAR_SHOW_AT=99')" "85%"
  assert_contains "$(_proj 'MODULES="cost"' 'COST_SHOW_AT=99')" "1.68"
}
test_project_cannot_set_cost_rate_thresholds() {
  _c_setup
  local out
  out=$(_proj 'MODULES="cost"
COST_WARN=1
COST_CRIT=1.5' 'COST_WARN=100
COST_CRIT=200')
  assert_contains "$out" "1.68"
  # global thresholds still win (CRIT colour would need colour; check parser denial directly)
  out=$(env -i PATH="$PATH" HOME="$H/home" ROOT="$ROOT" P="$H/proj/.claude/statusline.conf" LC_ALL=C "$TEST_BASH" -c '
    . "$ROOT/statusline-command.sh"
    for k in COST_WARN COST_CRIT RATE_WARN RATE_CRIT ALERT_CONTEXT ALERT_COST CONTEXT_BAR_SHOW_AT LAST_TURN_SHOW_AT; do
      _schema_lookup "$k"; printf "%s=%s " "$k" "$SCHEMA_PROJECT"
    done' </dev/null)
  assert_eq "COST_WARN=0 COST_CRIT=0 RATE_WARN=0 RATE_CRIT=0 ALERT_CONTEXT=0 ALERT_COST=0 CONTEXT_BAR_SHOW_AT=0 LAST_TURN_SHOW_AT=0 " "$out"
}
test_project_cannot_drop_alerts() {
  _c_setup
  assert_contains "$(_proj 'MODULES="user_host alerts"' 'MODULES="user_host"')" "ctx 85%"
  assert_eq "user@host" "$(_proj 'MODULES="user_host"' 'MODULES="user_host alerts"' | sed 's/ | .*//')"
}
