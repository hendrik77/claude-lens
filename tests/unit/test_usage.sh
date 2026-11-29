#!/usr/bin/env bash
# shellcheck disable=SC2016
# Usage (T7): cost thresholds, rate-limit windows/decimals/reset, `usage` module.

_u_setup() {
  H=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || exit 1
  trap 'rm -rf "$H"' EXIT
  mkdir -p "$H/home/.claude" "$H/lens"
}

# payload: cost 1.6834, 5h 32.4% (resets in 2h10m), 7d 51% (resets in 3d)
SUB='{"session_id":"s1","cost":{"total_cost_usd":1.6834},
 "rate_limits":{"five_hour":{"used_percentage":32.4,"resets_at":1700007800},
                "seven_day":{"used_percentage":51,"resets_at":1700300000}}}'
APIKEY='{"session_id":"s1","cost":{"total_cost_usd":0.42}}'

# _u PAYLOAD CONF [NO_COLOR=1|""] -- render at width 300; NO_COLOR unset when 3rd arg is "color"
_u() {
  [ -n "${H:-}" ] || _u_setup
  printf '%s\n' "$2" >"$H/home/.claude/statusline.conf"
  local nc=1
  [ "${3:-}" = color ] && nc=""
  env -i PATH="$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" TZ=UTC LC_ALL=C \
    USER=user HOSTNAME=host.example CLAUDE_LENS_NOW=1700000000 ${nc:+NO_COLOR=1} COLUMNS=300 \
    "$TEST_BASH" "$ROOT/statusline-command.sh" <<<"$1" 2>"$H/err"
}

_cost_at() {  # COST CONF -> plain output
  _u "{\"session_id\":\"s1\",\"cost\":{\"total_cost_usd\":$1}}" "MODULES=cost
$2"
}

test_dec_x100_parser() {
  local out
  out=$(env -i PATH="$PATH" ROOT="$ROOT" LC_ALL=C "$TEST_BASH" -c '
    . "$ROOT/statusline-command.sh"
    for s in 5 5. .5 0.5 1.5 1.50 01.234 1.235 12.999 "" abc 1e3 -1 1,5 "1 2" 1.2.3 9999999999999; do
      if _dec_x100 "$s"; then printf "<%s>=%s " "$s" "$REPLY"; else printf "<%s>=x " "$s"; fi
    done' </dev/null)
  assert_eq "<5>=500 <5.>=500 <.5>=50 <0.5>=50 <1.5>=150 <1.50>=150 <01.234>=123 <1.235>=124 <12.999>=1300 <>=x <abc>=x <1e3>=x <-1>=x <1,5>=x <1 2>=x <1.2.3>=x <9999999999999>=x " "$out"
}

test_cost_default_unchanged() {
  assert_eq '$1.68' "$(_u "$SUB" 'MODULES=cost
COLUMNS=1')"
  assert_eq '~$1.68' "$(_u "$SUB" 'MODULES=cost')"
}

test_cost_plain_colour_when_unset() {
  local out
  out=$(_u "$SUB" 'MODULES=cost
COLOR_COST=cyan
COLOR_OK=green' color)
  assert_eq $'\e[36m~$1.68\e[00m' "$out"
}

test_cost_threshold_edges() {
  local c='COLOR_OK=green
COLOR_WARN=yellow
COLOR_CRIT=red
COST_WARN=1.5
COST_CRIT=3
MODULES=cost'
  local o
  o=$(_u '{"cost":{"total_cost_usd":1.49}}' "$c" color); assert_eq $'\e[32m~$1.49\e[00m' "$o"
  o=$(_u '{"cost":{"total_cost_usd":1.5}}' "$c" color);  assert_eq $'\e[33m~$1.50\e[00m' "$o"
  o=$(_u '{"cost":{"total_cost_usd":2.99}}' "$c" color); assert_eq $'\e[33m~$2.99\e[00m' "$o"
  o=$(_u '{"cost":{"total_cost_usd":3}}' "$c" color);    assert_eq $'\e[31m~$3.00\e[00m' "$o"
}

test_cost_only_crit_or_only_warn() {
  local o
  o=$(_u '{"cost":{"total_cost_usd":2}}' 'COLOR_OK=green
COLOR_CRIT=red
COST_CRIT=2
MODULES=cost' color); assert_eq $'\e[31m~$2.00\e[00m' "$o"
  o=$(_u '{"cost":{"total_cost_usd":1}}' 'COLOR_OK=green
COLOR_WARN=yellow
COST_WARN=2
MODULES=cost' color); assert_eq $'\e[32m~$1.00\e[00m' "$o"
}

test_cost_invalid_thresholds_ignored() {
  local o
  o=$(_u "$SUB" 'COLOR_COST=cyan
COST_WARN=abc
COST_CRIT=1e3
MODULES=cost' color); assert_eq $'\e[36m~$1.68\e[00m' "$o"
  o=$(_u "$SUB" 'COLOR_COST=cyan
COLOR_CRIT=red
COST_WARN=abc
COST_CRIT=1,5
MODULES=cost' color); assert_eq $'\e[36m~$1.68\e[00m' "$o"
}

test_cost_exponent() {
  assert_eq '~$0.00' "$(_cost_at 1e-05 'COST_WARN=1')"
  assert_eq '~$120000.00' "$(_cost_at 1.2e5 'COST_WARN=1')"
}

test_cost_comma_locale() {
  locale -a 2>/dev/null | grep -qi '^de_DE\.utf-\?8$' || return 0
  local loc; loc=$(locale -a | grep -i '^de_DE\.utf-\?8$' | head -1)
  _u_setup
  printf 'COST_WARN=1.5\nMODULES=cost\n' >"$H/home/.claude/statusline.conf"
  local o
  o=$(env -i PATH="$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" TZ=UTC LC_ALL="$loc" \
    USER=user HOSTNAME=host.example CLAUDE_LENS_NOW=1700000000 NO_COLOR=1 COLUMNS=300 \
    "$TEST_BASH" "$ROOT/statusline-command.sh" <<<"$SUB")
  assert_eq '~$1.68' "$o"
}

test_rate_defaults_unchanged() {
  assert_eq '▓▓▓░░░ 51.00% week' "$(_u "$SUB" 'MODULES=rate_limit')"
  assert_eq '▓▓▓░░░ 51.00%w' "$(_u "$SUB" 'MODULES=rate_limit
COLUMNS=1')"
}

test_rate_decimals() {
  assert_eq '▓▓▓░░░ 51% week' "$(_u "$SUB" 'MODULES=rate_limit
RATE_LIMIT_DECIMALS=0')"
  assert_eq '▓▓▓░░░ 51.0% week' "$(_u "$SUB" 'MODULES=rate_limit
RATE_LIMIT_DECIMALS=1')"
  assert_eq '▓▓▓░░░ 51.00% week' "$(_u "$SUB" 'MODULES=rate_limit
RATE_LIMIT_DECIMALS=7')"
  assert_eq '▓▓▓░░░ 51.00% week' "$(_u "$SUB" 'MODULES=rate_limit
RATE_LIMIT_DECIMALS=x')"
}

test_rate_windows() {
  assert_eq '▓▓░░░░ 32.40% 5h' "$(_u "$SUB" 'MODULES=rate_limit
RATE_LIMIT_WINDOW=five_hour')"
  assert_eq '▓▓░░░░ 32.40% 5h · ▓▓▓░░░ 51.00% week' "$(_u "$SUB" 'MODULES=rate_limit
RATE_LIMIT_WINDOW=both')"
  assert_eq '▓▓▓░░░ 51.00% week' "$(_u "$SUB" 'MODULES=rate_limit
RATE_LIMIT_WINDOW=max')"
  local hi='{"rate_limits":{"five_hour":{"used_percentage":83.5},"seven_day":{"used_percentage":41}}}'
  assert_eq '▓▓▓▓▓░ 83.50% 5h' "$(_u "$hi" 'MODULES=rate_limit
RATE_LIMIT_WINDOW=max')"
  # tie goes to seven_day
  assert_eq '▓▓▓░░░ 50.00% week' "$(_u '{"rate_limits":{"five_hour":{"used_percentage":50},"seven_day":{"used_percentage":50}}}' 'MODULES=rate_limit
RATE_LIMIT_WINDOW=max')"
  # missing windows
  local only5='{"rate_limits":{"five_hour":{"used_percentage":10}}}'
  assert_eq '' "$(_u "$only5" 'MODULES=rate_limit')"
  assert_eq '▓░░░░░ 10.00% 5h' "$(_u "$only5" 'MODULES=rate_limit
RATE_LIMIT_WINDOW=both')"
  assert_eq '▓░░░░░ 10.00% 5h' "$(_u "$only5" 'MODULES=rate_limit
RATE_LIMIT_WINDOW=max')"
  assert_eq '' "$(_u "$APIKEY" 'MODULES=rate_limit
RATE_LIMIT_WINDOW=both')"
}

test_rate_threshold_edges() {
  local c='COLOR_OK=green
COLOR_WARN=yellow
COLOR_CRIT=red
RATE_WARN=60
RATE_CRIT=90
MODULES=rate_limit
RATE_LIMIT_DECIMALS=0'
  local o
  o=$(_u '{"rate_limits":{"seven_day":{"used_percentage":59}}}' "$c" color); assert_eq $'\e[32m▓▓▓▓░░ 59% week\e[00m' "$o"
  o=$(_u '{"rate_limits":{"seven_day":{"used_percentage":60}}}' "$c" color); assert_eq $'\e[33m▓▓▓▓░░ 60% week\e[00m' "$o"
  o=$(_u '{"rate_limits":{"seven_day":{"used_percentage":89}}}' "$c" color); assert_eq $'\e[33m▓▓▓▓▓░ 89% week\e[00m' "$o"
  o=$(_u '{"rate_limits":{"seven_day":{"used_percentage":90}}}' "$c" color); assert_eq $'\e[31m▓▓▓▓▓░ 90% week\e[00m' "$o"
}

test_rate_thresholds_default_to_bar() {
  local o
  o=$(_u '{"rate_limits":{"seven_day":{"used_percentage":50}}}' 'COLOR_OK=green
COLOR_WARN=yellow
BAR_WARN=50
RATE_WARN=abc
MODULES=rate_limit' color)
  assert_eq $'\e[33m▓▓▓░░░ 50.00% week\e[00m' "$o"
}

test_rate_reset_countdown() {
  assert_eq '▓▓▓░░░ 51.00% week ↻3d' "$(_u "$SUB" 'MODULES=rate_limit
RATE_LIMIT_RESET=1')"
  assert_eq '▓▓░░░░ 32.40% 5h ↻2h10m' "$(_u "$SUB" 'MODULES=rate_limit
RATE_LIMIT_WINDOW=five_hour
RATE_LIMIT_RESET=1')"
  assert_eq '▓▓░░░░ 32.40%w ↻2h10m' "$(_u "$SUB" 'MODULES=rate_limit
RATE_LIMIT_WINDOW=five_hour
RATE_LIMIT_RESET=1
COLUMNS=1')"
}

test_rate_reset_past_or_bad_hides() {
  local p='{"rate_limits":{"seven_day":{"used_percentage":51,"resets_at":1699999000}}}'
  assert_eq '▓▓▓░░░ 51.00% week' "$(_u "$p" 'MODULES=rate_limit
RATE_LIMIT_RESET=1')"
  p='{"rate_limits":{"seven_day":{"used_percentage":51,"resets_at":1700000000}}}'
  assert_eq '▓▓▓░░░ 51.00% week' "$(_u "$p" 'MODULES=rate_limit
RATE_LIMIT_RESET=1')"
  p='{"rate_limits":{"seven_day":{"used_percentage":51,"resets_at":"soon"}}}'
  assert_eq '▓▓▓░░░ 51.00% week' "$(_u "$p" 'MODULES=rate_limit
RATE_LIMIT_RESET=1')"
  # off by default even when resets_at is present
  assert_eq '▓▓▓░░░ 51.00% week' "$(_u "$SUB" 'MODULES=rate_limit')"
}

test_usage_module_compact() {
  assert_eq '$1.68 · 5h 32% · wk 51%' "$(_u "$SUB" 'MODULES=usage
COLUMNS=1')"
}

test_usage_module_full() {
  assert_eq '~$1.68 · 5h ▓▓░░░░ 32.40% · wk ▓▓▓░░░ 51.00%' "$(_u "$SUB" 'MODULES=usage')"
  assert_eq '~$1.68 · 5h ▓▓░░░░ 32% · wk ▓▓▓░░░ 51%' "$(_u "$SUB" 'MODULES=usage
RATE_LIMIT_DECIMALS=0')"
}

test_usage_api_key_only_cost() {
  assert_eq '~$0.42' "$(_u "$APIKEY" 'MODULES=usage')"
  assert_eq '$0.42' "$(_u "$APIKEY" 'MODULES=usage
COLUMNS=1')"
}

test_usage_parts_hide() {
  assert_eq '5h 32%' "$(_u '{"rate_limits":{"five_hour":{"used_percentage":32.4}}}' 'MODULES=usage
COLUMNS=1')"
  assert_eq '$1.68 · wk 51%' "$(_u '{"cost":{"total_cost_usd":1.6834},"rate_limits":{"seven_day":{"used_percentage":51}}}' 'MODULES=usage
COLUMNS=1')"
  assert_eq '' "$(_u '{}' 'MODULES=usage')"
}

test_usage_reset() {
  assert_eq '$1.68 · 5h 32% ↻2h10m · wk 51% ↻3d' "$(_u "$SUB" 'MODULES=usage
RATE_LIMIT_RESET=1
COLUMNS=1')"
}

test_usage_parts_coloured_separately() {
  local o
  o=$(_u "$SUB" 'MODULES=usage
COLUMNS=1
COLOR_COST=cyan
COLOR_OK=green
COLOR_WARN=yellow
COLOR_CRIT=red
COST_WARN=1
COST_CRIT=5
RATE_WARN=40
RATE_CRIT=90' color)
  assert_eq $'\e[33m$1.68\e[00m · \e[32m5h 32%\e[00m · \e[33mwk 51%\e[00m' "$o"
}

test_usage_ignores_window_setting() {
  assert_eq '$1.68 · 5h 32% · wk 51%' "$(_u "$SUB" 'MODULES=usage
RATE_LIMIT_WINDOW=five_hour
COLUMNS=1')"
}

test_power_user_preset_sets_decimals() {
  assert_eq '▓▓▓░░░ 51% week' "$(_u "$SUB" 'PRESET=power-user
MODULES=rate_limit')"
  assert_eq '▓▓▓░░░ 51.00% week' "$(_u "$SUB" 'PRESET=power-user
MODULES=rate_limit
RATE_LIMIT_DECIMALS=2')"
}

test_rate_reset_milliseconds_and_far_future() {
  local p='{"rate_limits":{"seven_day":{"used_percentage":51,"resets_at":1700007800000}}}'
  assert_eq '▓▓▓░░░ 51.00% week ↻2h10m' "$(_u "$p" 'MODULES=rate_limit
RATE_LIMIT_RESET=1')"
  p='{"rate_limits":{"seven_day":{"used_percentage":51,"resets_at":1700000000000}}}'
  assert_eq '▓▓▓░░░ 51.00% week' "$(_u "$p" 'MODULES=rate_limit
RATE_LIMIT_RESET=1')"
  # 400 days (34560000s) still shows, one second more hides
  p='{"rate_limits":{"seven_day":{"used_percentage":51,"resets_at":1734560000}}}'
  assert_eq '▓▓▓░░░ 51.00% week ↻400d' "$(_u "$p" 'MODULES=rate_limit
RATE_LIMIT_RESET=1')"
  p='{"rate_limits":{"seven_day":{"used_percentage":51,"resets_at":1734560001}}}'
  assert_eq '▓▓▓░░░ 51.00% week' "$(_u "$p" 'MODULES=rate_limit
RATE_LIMIT_RESET=1')"
}

test_rate_reset_truthy_values() {
  local v
  for v in 1 true yes on; do
    assert_eq '▓▓▓░░░ 51.00% week ↻3d' "$(_u "$SUB" "MODULES=rate_limit
RATE_LIMIT_RESET=$v")" "RATE_LIMIT_RESET=$v"
  done
  for v in 0 false no off maybe; do
    assert_eq '▓▓▓░░░ 51.00% week' "$(_u "$SUB" "MODULES=rate_limit
RATE_LIMIT_RESET=$v")" "RATE_LIMIT_RESET=$v"
  done
}

test_cost_crit_zero_is_always_crit() {
  local o
  o=$(_u '{"cost":{"total_cost_usd":0}}' 'COLOR_OK=green
COLOR_CRIT=red
COST_CRIT=0
MODULES=cost' color)
  assert_eq $'\e[31m~$0.00\e[00m' "$o"
}
