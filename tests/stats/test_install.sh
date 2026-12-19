#!/usr/bin/env bash
# install.sh --stats / --no-stats (ADR-0008).

_i_setup() {
  T=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || exit 1
  trap 'rm -rf "$T"' EXIT
  mkdir -p "$T/home"
  D="$T/home/.claude"
}

_i_run() { OUT=$(HOME="$T/home" "${TEST_BASH:-bash}" "$ROOT/install.sh" -y "$@" 2>&1); RC=$?; }

test_stats_flag_creates_dir_and_wires_session_end() {
  _i_setup
  _i_run --claude-dir "$D" --stats
  assert_status 0 "$RC" "$OUT"
  [ -d "$D/lens/stats" ] || fail "lens/stats not created"
  assert_eq "1" "$(jq '[.hooks.SessionEnd[].hooks[].command | select(contains("lens-hook.sh"))] | length' "$D/settings.json")"
  assert_eq "1" "$(jq '[.hooks.PostToolUseFailure[].hooks[].command | select(contains("lens-hook.sh"))] | length' "$D/settings.json")"
}

test_default_install_leaves_stats_off() {
  _i_setup
  _i_run --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  [ ! -e "$D/lens/stats" ] || fail "stats must be opt-in"
}

test_rerun_is_idempotent_and_adds_session_end_to_old_install() {
  _i_setup
  mkdir -p "$D"
  # a v1.3-style install: lens hook on Stop only
  printf '%s\n' '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"bash ~/.claude/lens-hook.sh"}]}]}}' >"$D/settings.json"
  _i_run --claude-dir "$D" --stats
  assert_status 0 "$RC" "$OUT"
  jq -S . "$D/settings.json" >"$T/first"
  _i_run --claude-dir "$D" --stats
  assert_status 0 "$RC" "$OUT"
  jq -S . "$D/settings.json" >"$T/second"
  assert_eq "$(cat "$T/first")" "$(cat "$T/second")"
  assert_eq "1" "$(jq '.hooks.SessionEnd | length' "$D/settings.json")"
}

test_no_stats_keeps_logs() {
  _i_setup
  _i_run --claude-dir "$D" --stats
  echo '{}' >"$D/lens/stats/2023-11-14.jsonl"
  _i_run --claude-dir "$D" --no-stats
  assert_status 0 "$RC" "$OUT"
  [ ! -d "$D/lens/stats" ] || fail "stats dir still there"
  assert_file_exists "$D/lens/stats.off/2023-11-14.jsonl"
  _i_run --claude-dir "$D" --stats
  assert_file_exists "$D/lens/stats/2023-11-14.jsonl"
}

test_dry_run_creates_nothing() {
  _i_setup
  _i_run --claude-dir "$D" --stats --dry-run
  assert_status 0 "$RC" "$OUT"
  assert_contains "$OUT" "turn on stats"
  [ ! -e "$D" ] || fail "dry run created $D"
}

test_no_stats_merges_into_existing_stats_off() {
  _i_setup
  _i_run --claude-dir "$D" --stats
  mkdir -p "$D/lens/stats.off"
  echo old >"$D/lens/stats.off/2023-11-14.jsonl"
  echo new >"$D/lens/stats/2023-11-14.jsonl"
  _i_run --claude-dir "$D" --no-stats
  assert_status 0 "$RC" "$OUT"
  assert_eq "old" "$(cat "$D/lens/stats.off/2023-11-14.jsonl")"
  assert_eq "new" "$(cat "$D/lens/stats.off/2023-11-14.jsonl.1")"
  [ ! -d "$D/lens/stats" ] || fail "stats dir still there"
}
