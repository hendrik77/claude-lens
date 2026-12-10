#!/usr/bin/env bash
# Stats log written by lens-hook.sh (ADR-0008).

_s_setup() {
  H=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || exit 1
  trap 'rm -rf "$H"' EXIT
  export CLAUDE_LENS_DIR="$H/lens" TZ=UTC
  export HOME="$H/home"
  mkdir -p "$HOME"
}

# _ev TS JSON
_ev() {
  CLAUDE_LENS_NOW="$1" "$TEST_BASH" "$ROOT/lens-hook.sh" <<<"$2"
}

_names() { local f out=""; for f in "$1"/*; do out="$out ${f##*/}"; done; printf '%s' "${out# }"; }
_log() { cat "$CLAUDE_LENS_DIR"/stats/*.jsonl 2>/dev/null; }

test_event_sequence_writes_expected_jsonl() {
  _s_setup
  mkdir -p "$CLAUDE_LENS_DIR/stats"
  _ev 1700000000 '{"session_id":"s1","hook_event_name":"SessionStart","source":"startup"}'
  _ev 1700000005 '{"session_id":"s1","hook_event_name":"UserPromptSubmit","prompt":"my secret prompt"}'
  _ev 1700000006 '{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"cat /etc/secret"}}'
  _ev 1700000007 '{"session_id":"s1","hook_event_name":"PostToolUseFailure","tool_name":"Bash"}'
  _ev 1700000008 '{"session_id":"s1","hook_event_name":"PreCompact","trigger":"auto"}'
  printf '168 5000 3 1\n' >"$CLAUDE_LENS_DIR/s1.cost"
  _ev 1700000017 '{"session_id":"s1","hook_event_name":"Stop"}'
  _ev 1700000020 '{"session_id":"s1","hook_event_name":"SessionEnd"}'
  local want
  want='{"v":1,"ts":1700000000,"ev":"session_start","sid":"s1","src":"startup"}
{"v":1,"ts":1700000005,"ev":"turn_start","sid":"s1"}
{"v":1,"ts":1700000006,"ev":"tool","sid":"s1","tool":"Bash"}
{"v":1,"ts":1700000007,"ev":"tool_fail","sid":"s1","tool":"Bash"}
{"v":1,"ts":1700000008,"ev":"compact","sid":"s1"}
{"v":1,"ts":1700000017,"ev":"turn_end","sid":"s1","dur_s":12,"cost_x100":168}
{"v":1,"ts":1700000020,"ev":"session_end","sid":"s1","cost_x100":168}'
  assert_eq "$want" "$(cat "$CLAUDE_LENS_DIR/stats/2023-11-14.jsonl")"
  assert_not_contains "$(_log)" "secret"
}

test_local_date_follows_tz() {
  _s_setup
  mkdir -p "$CLAUDE_LENS_DIR/stats"
  TZ=Pacific/Auckland _ev 1700000000 '{"session_id":"s1","hook_event_name":"SessionStart","source":"startup"}'
  assert_file_exists "$CLAUDE_LENS_DIR/stats/2023-11-15.jsonl"
}

test_duplicate_stop_logs_one_turn_end() {
  _s_setup
  mkdir -p "$CLAUDE_LENS_DIR/stats"
  _ev 100 '{"session_id":"s1","hook_event_name":"UserPromptSubmit"}'
  _ev 110 '{"session_id":"s1","hook_event_name":"Stop"}'
  _ev 111 '{"session_id":"s1","hook_event_name":"Stop"}'
  assert_eq "1" "$(_log | grep -c turn_end)"
}

test_disabled_writes_no_files() {
  _s_setup
  _ev 1700000000 '{"session_id":"s1","hook_event_name":"SessionStart","source":"startup"}'
  _ev 1700000005 '{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash"}'
  assert_eq "no" "$([ -e "$CLAUDE_LENS_DIR/stats" ] && echo yes || echo no)"
  # only the session state file is there
  assert_eq "s1.json" "$(_names "$CLAUDE_LENS_DIR")"
}

test_twenty_parallel_hooks_make_twenty_valid_lines() {
  _s_setup
  mkdir -p "$CLAUDE_LENS_DIR/stats"
  local i
  for i in $(seq 1 20); do
    _ev 1700000000 '{"session_id":"p'"$i"'","hook_event_name":"PreToolUse","tool_name":"Read","tool_input":{"file_path":"/x"}}' &
  done
  wait
  assert_eq "20" "$(wc -l <"$CLAUDE_LENS_DIR/stats/2023-11-14.jsonl" | tr -d ' ')"
  assert_eq "20" "$(jq -c 'select(.v == 1 and .ev == "tool")' "$CLAUDE_LENS_DIR/stats/2023-11-14.jsonl" | wc -l | tr -d ' ')"
}

test_retention_prunes_old_files_on_session_start() {
  _s_setup
  mkdir -p "$CLAUDE_LENS_DIR/stats"
  : >"$CLAUDE_LENS_DIR/stats/2023-01-01.jsonl"
  : >"$CLAUDE_LENS_DIR/stats/2023-08-15.jsonl"
  : >"$CLAUDE_LENS_DIR/stats/2023-08-16.jsonl"
  : >"$CLAUDE_LENS_DIR/stats/notes.txt"
  # cutoff for 90 days before 2023-11-14 is 2023-08-16 (kept)
  _ev 1700000000 '{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"X"}'
  assert_file_exists "$CLAUDE_LENS_DIR/stats/2023-01-01.jsonl" "pruning only happens on SessionStart"
  _ev 1700000001 '{"session_id":"s1","hook_event_name":"SessionStart","source":"startup"}'
  assert_eq "2023-08-16.jsonl 2023-11-14.jsonl notes.txt" "$(_names "$CLAUDE_LENS_DIR/stats")"
}

test_retention_days_is_configurable() {
  _s_setup
  mkdir -p "$CLAUDE_LENS_DIR/stats"
  : >"$CLAUDE_LENS_DIR/stats/2023-11-10.jsonl"
  : >"$CLAUDE_LENS_DIR/stats/2023-11-13.jsonl"
  STATS_RETENTION_DAYS=2 _ev 1700000000 '{"session_id":"s1","hook_event_name":"SessionStart","source":"startup"}'
  assert_eq "2023-11-13.jsonl 2023-11-14.jsonl" "$(_names "$CLAUDE_LENS_DIR/stats")"
}

test_unwritable_stats_dir_is_silent_and_exits_zero() {
  _s_setup
  mkdir -p "$CLAUDE_LENS_DIR/stats"
  chmod 555 "$CLAUDE_LENS_DIR/stats"
  if [ -w "$CLAUDE_LENS_DIR/stats" ]; then chmod 755 "$CLAUDE_LENS_DIR/stats"; return 0; fi  # running as root
  local out rc
  out=$(CLAUDE_LENS_NOW=1700000000 "$TEST_BASH" "$ROOT/lens-hook.sh" 2>&1 <<<'{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash"}')
  rc=$?
  chmod 755 "$CLAUDE_LENS_DIR/stats"
  assert_status 0 "$rc"
  assert_empty "$out"
}

test_cost_file_with_junk_is_ignored() {
  _s_setup
  mkdir -p "$CLAUDE_LENS_DIR/stats"
  printf 'abc\n' >"$CLAUDE_LENS_DIR/s1.cost"
  _ev 1700000000 '{"session_id":"s1","hook_event_name":"SessionEnd"}'
  assert_eq '{"v":1,"ts":1700000000,"ev":"session_end","sid":"s1"}' "$(_log)"
}

test_statusline_writes_cost_snapshot_only_when_enabled_and_changed() {
  _s_setup
  local payload='{"session_id":"s1","cost":{"total_cost_usd":1.68,"total_duration_ms":5000,"total_lines_added":3,"total_lines_removed":1}}'
  CLAUDE_LENS_NOW=1700000000 "$TEST_BASH" "$ROOT/statusline-command.sh" <<<"$payload" >/dev/null
  assert_eq "no" "$([ -e "$CLAUDE_LENS_DIR/s1.cost" ] && echo yes || echo no)"
  mkdir -p "$CLAUDE_LENS_DIR/stats"
  CLAUDE_LENS_NOW=1700000000 "$TEST_BASH" "$ROOT/statusline-command.sh" <<<"$payload" >/dev/null
  assert_eq "168 5000 3 1" "$(cat "$CLAUDE_LENS_DIR/s1.cost")"
  # Age the file and the reference; a rewrite would make the file newer.
  touch -t 200001010000 "$CLAUDE_LENS_DIR/s1.cost"
  touch -t 200101010000 "$H/ref"
  CLAUDE_LENS_NOW=1700000000 "$TEST_BASH" "$ROOT/statusline-command.sh" <<<"$payload" >/dev/null
  assert_eq "no" "$([ "$CLAUDE_LENS_DIR/s1.cost" -nt "$H/ref" ] && echo yes || echo no)" "unchanged value is rewritten"
  payload=${payload/1.68/2.5}
  CLAUDE_LENS_NOW=1700000000 "$TEST_BASH" "$ROOT/statusline-command.sh" <<<"$payload" >/dev/null
  assert_eq "250 5000 3 1" "$(cat "$CLAUDE_LENS_DIR/s1.cost")"
}

test_oversized_retention_does_not_break_state() {
  _s_setup
  STATS_RETENTION_DAYS=99999999999999 _ev 1700000000 '{"session_id":"s1","hook_event_name":"SessionStart","source":"startup"}'
  assert_file_exists "$CLAUDE_LENS_DIR/s1.json"
  mkdir -p "$CLAUDE_LENS_DIR/stats"
  STATS_RETENTION_DAYS=99999 _ev 1700000001 '{"session_id":"s2","hook_event_name":"SessionStart","source":"startup"}'
  assert_file_exists "$CLAUDE_LENS_DIR/s2.json"
}

test_log_never_contains_prompt_input_or_paths() {
  _s_setup
  mkdir -p "$CLAUDE_LENS_DIR/stats"
  _ev 1 '{"session_id":"s1","hook_event_name":"UserPromptSubmit","prompt":"SECRETPROMPT"}'
  _ev 2 '{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Edit","tool_input":{"file_path":"/home/SECRETPATH/x","command":"SECRETCMD","content":"SECRETBODY"},"cwd":"/SECRETCWD"}'
  _ev 3 '{"session_id":"s1","hook_event_name":"PostToolUseFailure","tool_name":"Bash","tool_input":{"command":"SECRETCMD"},"error":"SECRETERR"}'
  _ev 4 '{"session_id":"s1","hook_event_name":"Notification","message":"SECRETMSG"}'
  _ev 5 '{"session_id":"s1","hook_event_name":"Stop"}'
  assert_not_contains "$(_log)" "SECRET"
  assert_eq "4" "$(_log | wc -l | tr -d ' ')"
}
