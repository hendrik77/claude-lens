#!/usr/bin/env bash
# shellcheck disable=SC2016  # test code is passed to child shells in single quotes
# Core of statusline-command.sh (T1): library guard, number formatting, _def,
# pipeline, layout, test hooks, config overrides, locale safety.

PAYLOAD="$ROOT/tests/fixtures/payloads/full-subscriber.json"

_core_setup() {
  H=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || exit 1
  trap 'rm -rf "$H"' EXIT
  mkdir -p "$H/home/.claude" "$H/lens" "$H/bin"
}

# _lens [VAR=value ...] -- run the script on the full-subscriber payload.
# Colour is on unless NO_COLOR=1 is passed. Output goes to stdout.
_lens() {
  env -i PATH="$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" TZ=UTC LC_ALL=C \
    USER=user HOSTNAME=host.example CLAUDE_LENS_NOW=1700000000 "$@" \
    "$TEST_BASH" "$ROOT/statusline-command.sh" <"${PAYLOAD_FILE:-$PAYLOAD}" 2>"$H/err"
}

# _lib CODE -- run CODE in a bash that has sourced the script as a library.
_lib() {
  env -i PATH="$PATH" HOME="$H/home" LC_ALL="${LIB_LOCALE:-C}" ROOT="$ROOT" \
    "$TEST_BASH" -c '. "$ROOT/statusline-command.sh"; '"$1" </dev/null
}

# ── library guard ──────────────────────────────────────────────────────────
test_sourcing_has_no_side_effects() {
  _core_setup
  : >"$H/before"
  out=$(env -i PATH="$PATH" HOME="$H/home" ROOT="$ROOT" "$TEST_BASH" -c '
    . "$ROOT/statusline-command.sh"; rc=$?
    printf "rc=%s main=%s mods=[%s] ver=%s" "$rc" "$(declare -F main)" "${MODULES-unset}" "$CLAUDE_LENS_VERSION"
  ' </dev/null 2>"$H/err")
  assert_eq 'rc=0 main=main mods=[unset] ver=1.1.0' "$out"
  assert_empty "$(cat "$H/err")" "sourcing must not write to stderr"
  assert_eq "" "$(ls -A "$H/home/.claude")" "sourcing must not create files"
}

test_sourcing_does_not_read_stdin_or_config() {
  _core_setup
  printf 'MODULES="cost"\necho CONF-RAN\n' >"$H/home/.claude/statusline.conf"
  out=$(printf '{"cwd":"/x"}' | env -i PATH="$PATH" HOME="$H/home" ROOT="$ROOT" "$TEST_BASH" -c '
    . "$ROOT/statusline-command.sh"; cat')
  assert_eq '{"cwd":"/x"}' "$out" "stdin was consumed by sourcing"
}

test_runs_when_executed_not_sourced() {
  _core_setup
  out=$(_lens NO_COLOR=1 MODULES="cost")
  assert_eq '~$1.68' "$out"
}

test_version_variable() {
  _core_setup
  assert_eq '1.1.0' "$(_lib 'printf %s "$CLAUDE_LENS_VERSION"')"
}

# ── _fmt_fixed ─────────────────────────────────────────────────────────────
test_fmt_fixed_two_decimals() {
  _core_setup
  assert_eq '1.68|0.00|0.05|0.10|123456789012.99|5.00' "$(_lib '
    for x in 168 0 5 10 12345678901299 500; do _fmt_fixed "$x" 2; printf "%s|" "$REPLY"; done' | sed 's/|$//')"
}

test_fmt_fixed_rounds_for_fewer_decimals() {
  _core_setup
  assert_eq '2 1 2 0 | 1.7 0.1 0.0 1.5' "$(_lib '
    for x in 168 149 150 49; do _fmt_fixed "$x" 0; printf "%s " "$REPLY"; done; printf "| ";
    for x in 168 5 4 150; do _fmt_fixed "$x" 1; printf "%s " "$REPLY"; done' | sed 's/ $//')"
}

test_fmt_fixed_negative_and_leading_zeros() {
  _core_setup
  assert_eq '-1.68 1.68 0.00' "$(_lib '
    for x in -168 0168 -0; do _fmt_fixed "$x" 2; printf "%s " "$REPLY"; done' | sed 's/ $//')"
}

test_fmt_fixed_rejects_non_integers() {
  _core_setup
  # exponent and decimal input must never reach arithmetic
  out=$(_lib 'for x in 1e-05 1E+3 1.5 abc ""; do _fmt_fixed "$x" 2; printf "[%s:%s]" "$?" "$REPLY"; done')
  assert_eq '[1:][1:][1:][1:][1:]' "$out"
}

test_exponent_cost_payload_renders() {
  _core_setup
  PAYLOAD_FILE="$ROOT/tests/fixtures/payloads/exponent-cost.json"
  out=$(_lens NO_COLOR=1 MODULES="cost duration tokens")
  assert_eq '~$0.00 | ⏱ 1s | 2k/200k tokens' "$out"
  assert_empty "$(cat "$H/err")"
}

test_ties_round_to_even_like_v1_0() {
  _core_setup
  printf '{"session_id":"t","context_window":{"total_input_tokens":2500,"context_window_size":500000},"rate_limits":{"seven_day":{"used_percentage":42.5}},"cost":{"total_cost_usd":0.125}}' >"$H/p.json"
  PAYLOAD_FILE="$H/p.json"
  out=$(_lens NO_COLOR=1 MODULES="tokens context_bar rate_limit cost")
  assert_eq '2k/500k tokens | ░░░░░░░░ 0% | ▓▓▓░░░ 42.50% week | ~$0.12' "$out"
}

# ── _def ───────────────────────────────────────────────────────────────────
test_def_sets_only_when_empty_or_unset() {
  _core_setup
  out=$(_lib '
    unset A; _def A one; printf "%s," "$A"
    B=""; _def B two; printf "%s," "$B"
    C=keep; _def C three; printf "%s," "$C"
    D="a b"; _def D x; printf "%s" "$D"')
  assert_eq 'one,two,keep,a b' "$out"
}

test_def_color_keys_use_declared_not_empty() {
  _core_setup
  out=$(_lib '
    COLOR_A=""; _def COLOR_A red; printf "[%s]" "${COLOR_A-unset}"
    unset COLOR_B; _def COLOR_B blue; printf "[%s]" "${COLOR_B-unset}"
    COLOR_C=green; _def COLOR_C red; printf "[%s]" "$COLOR_C"')
  assert_eq '[][blue][green]' "$out"
}

test_def_rejects_bad_names() {
  _core_setup
  out=$(_lib '_def "x[0]" 1; echo "rc=$?"; _def "a b" 1; echo "rc=$?"; _def "" 1; echo "rc=$?"')
  assert_eq "$(printf 'rc=1\nrc=1\nrc=1')" "$out"
}

# ── schema ─────────────────────────────────────────────────────────────────
test_conf_schema_lists_existing_keys() {
  _core_setup
  out=$(_lib 'for k in MODULES SEPARATOR SECOND_LINE_BREAK BAR_WARN THEME NO_EMOJI COLOR_GIT; do
      _schema_lookup "$k" && printf "%s=%s/%s " "$k" "$SCHEMA_TYPE" "$SCHEMA_PROJECT"; done')
  assert_contains "$out" 'MODULES=modules/'
  assert_contains "$out" 'SECOND_LINE_BREAK=int/'
  assert_contains "$out" 'THEME=enum:'
  assert_contains "$out" 'COLOR_GIT=color/'
  assert_contains "$out" 'NO_EMOJI=bool/'
}

# ── layout ─────────────────────────────────────────────────────────────────
test_two_line_split_counts_rendered_modules_only() {
  _core_setup
  # permission is hidden (no state), bogus is unknown: neither may take a slot
  out=$(_lens NO_COLOR=1 CLAUDE_LENS_WIDTH=30 SECOND_LINE_BREAK=2 \
    MODULES="permission bogus user_host model cost session_id")
  assert_eq "$(printf 'u@host | sonnet 4.6\n$1.68 | #0a1b')" "$out"
}

test_two_line_split_non_numeric_break_is_off_and_quiet() {
  _core_setup
  out=$(_lens NO_COLOR=1 CLAUDE_LENS_WIDTH=30 SECOND_LINE_BREAK=3x MODULES="user_host model cost session_id")
  assert_eq 'u@host | sonnet 4.6 | $1.68 | #0a1b' "$out"
  assert_empty "$(cat "$H/err")"
}

test_width_hook_beats_columns() {
  _core_setup
  out=$(_lens NO_COLOR=1 COLUMNS=500 CLAUDE_LENS_WIDTH=20 MODULES="user_host model")
  assert_eq 'u@host | sonnet 4.6' "$out"
  out=$(_lens NO_COLOR=1 COLUMNS=20 CLAUDE_LENS_WIDTH=500 MODULES="user_host model")
  assert_eq 'user@host | claude-sonnet-4-6' "$out"
}

test_c_locale_width_counts_characters() {
  _core_setup
  # "a·b" is 3 characters but 4 bytes in the C locale
  out=$(_lib 'x="a·b"; _vlen "$x"; printf "%s" "$REPLY"')
  assert_eq '3' "$out"
  out=$(LIB_LOCALE=C _lib 'x="日本語"; _vlen "$x"; printf "%s" "$REPLY"')
  assert_eq '3' "$out"
}

test_truncation_never_splits_a_utf8_character() {
  _core_setup
  # "äö" is 4 bytes in the C locale; cutting at 3 bytes must drop the half "ö"
  out=$(_lib 'x="äö"; _trunc "$x" 3; printf "%s" "$REPLY"')
  assert_eq 'ä' "$out"
  out=$(_lib 'x="abc日本"; _trunc "$x" 4; printf "%s" "$REPLY"')
  assert_eq 'abc' "$out"
  out=$(_lib 'x="abc日本"; _trunc "$x" 6; printf "%s" "$REPLY"')
  assert_eq 'abc日' "$out"
}

test_strip_ansi_removes_only_sgr_sequences() {
  _core_setup
  out=$(_lib '
    e=$(printf "\033")
    _strip_ansi "${e}[01;32mgreen${e}[00m and ${e}[1mbold${e}[0m"; printf "[%s]" "$REPLY"
    _strip_ansi "plain"; printf "[%s]" "$REPLY"
    x="${e}[2Kkeep ${e}[31"; _strip_ansi "$x"; [[ "$REPLY" == "$x" ]] && printf "[unchanged]"')
  assert_eq '[green and bold][plain][unchanged]' "$out"
}

# ── NO_COLOR / colour ──────────────────────────────────────────────────────
test_no_color_set_in_config_disables_colour() {
  _core_setup
  printf 'MODULES="user_host cost"\nNO_COLOR=1\n' >"$H/home/.claude/statusline.conf"
  out=$(_lens)
  assert_eq 'user@host | ~$1.68' "$out"
}

test_colour_present_without_no_color() {
  _core_setup
  printf 'MODULES="user_host cost"\n' >"$H/home/.claude/statusline.conf"
  out=$(_lens)
  assert_contains "$out" "$(printf '\033[')"
}

# ── test hooks ─────────────────────────────────────────────────────────────
test_conf_hook_selects_config_file() {
  _core_setup
  printf 'MODULES="cost"\n' >"$H/other.conf"
  printf 'MODULES="user_host"\n' >"$H/home/.claude/statusline.conf"
  assert_eq '~$1.68' "$(_lens NO_COLOR=1 CLAUDE_LENS_CONF="$H/other.conf")"
  assert_eq 'user@host' "$(_lens NO_COLOR=1)"
}

test_now_hook_drives_waiting_age() {
  _core_setup
  printf '{"waiting":true,"waiting_since":1699999940}\n' >"$H/lens/0a1b2c3d-4e5f-6789-abcd-ef0123456789.json"
  assert_eq '! needs permission 1m' "$(_lens NO_COLOR=1 NO_EMOJI=1 MODULES=waiting)"
  assert_eq '! needs permission 10s' "$(_lens NO_COLOR=1 NO_EMOJI=1 MODULES=waiting CLAUDE_LENS_NOW=1699999950)"
}

test_dir_and_cache_hooks() {
  _core_setup
  out=$(env -i PATH="$PATH" HOME="$H/home" CLAUDE_LENS_DIR=/d "$TEST_BASH" -c '
    . "$1"; lens_init_env; printf "%s %s" "$LENS_DIR" "$LENS_CACHE"' _ "$ROOT/statusline-command.sh")
  assert_eq '/d /d/cache' "$out"
  out=$(env -i PATH="$PATH" HOME="$H/home" CLAUDE_LENS_CACHE=/c "$TEST_BASH" -c '
    . "$1"; lens_init_env; printf "%s %s" "$LENS_DIR" "$LENS_CACHE"' _ "$ROOT/statusline-command.sh")
  assert_eq "$H/home/.claude/lens /c" "$out"
}

# ── config can override modules ────────────────────────────────────────────
test_config_render_function_overrides_builtin() {
  _core_setup
  cat >"$H/home/.claude/statusline.conf" <<'EOF'
MODULES="cost hello user_host"
render_cost_full() { printf 'MYCOST'; }
render_hello_full() { printf 'hi'; }
EOF
  assert_eq 'MYCOST | hi | user@host' "$(_lens NO_COLOR=1)"
}

test_config_override_applies_in_compact_mode_too() {
  _core_setup
  cat >"$H/home/.claude/statusline.conf" <<'EOF'
MODULES="cost model"
render_cost_compact() { printf 'C!'; }
EOF
  assert_eq 'C! | sonnet 4.6' "$(_lens NO_COLOR=1 CLAUDE_LENS_WIDTH=5)"
}

test_config_override_can_use_paint_and_builtin_helper() {
  _core_setup
  cat >"$H/home/.claude/statusline.conf" <<'EOF'
MODULES="cost"
render_cost_full() { paint COST "[$(lens_builtin cost compact)]"; }
EOF
  assert_eq '[$1.68]' "$(_lens NO_COLOR=1)"
}

# ── no forks that the environment already answers ──────────────────────────
test_user_and_host_come_from_environment_not_forks() {
  _core_setup
  for c in whoami hostname; do
    printf '#!/bin/sh\necho WRONG\n' >"$H/bin/$c"; chmod +x "$H/bin/$c"
  done
  out=$(_lens NO_COLOR=1 PATH="$H/bin:$PATH" USER=alice HOSTNAME=box.local.lan MODULES="user_host")
  assert_eq 'alice@box' "$out"
}

test_user_and_host_fall_back_to_commands() {
  _core_setup
  printf '#!/bin/sh\necho bob\n' >"$H/bin/whoami"
  printf '#!/bin/sh\necho mac\n' >"$H/bin/hostname"
  chmod +x "$H/bin/whoami" "$H/bin/hostname"
  out=$(env -i PATH="$H/bin:$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" NO_COLOR=1 MODULES=user_host \
    "$TEST_BASH" -c 'unset HOSTNAME USER LOGNAME; . "$1"; main' _ "$ROOT/statusline-command.sh" <"$PAYLOAD")
  assert_eq 'bob@mac' "$out"
}

test_script_has_no_awk() {
  hits=$(grep -nE '(^|[^A-Za-z_])awk([^A-Za-z_]|$)' "$ROOT/statusline-command.sh" | grep -vE '^[0-9]+:[[:space:]]*#' || true)
  assert_empty "$hits" "awk is not allowed in the runtime"
}

test_git_status_does_not_take_optional_locks() {
  _core_setup
  cat >"$H/bin/git" <<EOF
#!/bin/sh
echo "locks=\$GIT_OPTIONAL_LOCKS args=\$*" >>"$H/gitlog"
case "\$*" in *rev-parse*) echo main ;; esac
EOF
  chmod +x "$H/bin/git"
  _lens NO_COLOR=1 PATH="$H/bin:$PATH" MODULES=git >/dev/null
  assert_contains "$(cat "$H/gitlog")" 'locks=0 args=-c core.fsmonitor=false -C /work/demo/app status --porcelain=v2 --branch'
}

# ── lens-hook.sh ───────────────────────────────────────────────────────────
test_hook_uses_now_hook_and_ignores_date() {
  _core_setup
  printf '#!/bin/sh\necho 1\n' >"$H/bin/date"; chmod +x "$H/bin/date"
  printf '{"session_id":"s1","hook_event_name":"Stop"}' |
    env -i PATH="$H/bin:$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" CLAUDE_LENS_NOW=1700000123 \
      "$TEST_BASH" "$ROOT/lens-hook.sh"
  assert_eq '1700000123' "$(jq -r .turn_ended_at "$H/lens/s1.json")"
}

test_hook_rejects_unsafe_session_ids() {
  _core_setup
  printf '{"session_id":"../evil","hook_event_name":"Stop"}' |
    env -i PATH="$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" "$TEST_BASH" "$ROOT/lens-hook.sh"
  assert_eq "" "$(ls -A "$H/lens")"
}

# ── config sourced at top level, internals protected ───────────────────────
test_declare_in_config_is_global() {
  _core_setup
  cat >"$H/home/.claude/statusline.conf" <<'EOF2'
declare COLOR_COST=""
declare MODULES="cost user_host"
declare -a PARTS=(a b)
typeset -x EXPORTED=yes
render_user_host_full() { printf '%s' "${PARTS[1]}"; }
EOF2
  out=$(_lens)
  assert_eq '~$1.68 | b' "$(printf '%s' "$out" | sed "s/$(printf '\033')\[[0-9;]*m//g")"
  # COLOR_COST declared empty: cost has no colour escape of its own
  assert_not_contains "$(printf '%s' "$out" | sed 's/.*| //')" "$(printf '\033')" 
}

test_config_cannot_break_internals() {
  _core_setup
  cat >"$H/home/.claude/statusline.conf" <<'EOF2'
MODULES="cost model"
main() { echo BROKEN; }
paint() { :; }
icon() { :; }
EOF2
  assert_eq '~$1.68 | claude-sonnet-4-6' "$(_lens NO_COLOR=1)"
}

test_int_or_rejects_overlong_numbers() {
  _core_setup
  out=$(_lib 'A=12345678901234567890; _int_or A 7; B=007; _int_or B 9; C=x; _int_or C 7; printf "%s %s %s" "$A" "$B" "$C"')
  assert_eq "7 7 7" "$out"
}

test_utf8_locale_length_and_truncation() {
  _core_setup
  out=$(LIB_LOCALE=C.UTF-8 _lib 'x="a·日"; _vlen "$x"; printf "%s " "$REPLY"; _trunc "$x" 2; printf "%s" "$REPLY"')
  assert_eq '3 a·' "$out"
}
