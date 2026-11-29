#!/usr/bin/env bash
# Characterises lens-hook.sh (v1.0): folds hook events into the state file.

_hook_setup() {
  H=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || exit 1
  mkdir -p "$H/home"
  export HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" TZ=UTC
  export LENS_REAL_PATH="$PATH"
  export PATH="$ROOT/tests/stubs:$PATH"
  export FAKE_NOW=1700000000
}

# _event JSON_STRING [NOW]
_event() {
  FAKE_NOW="${2:-1700000000}" "$TEST_BASH" "$ROOT/lens-hook.sh" <<<"$1"
}

_state() { jq -c "$1" "$CLAUDE_LENS_DIR/s1.json"; }

test_prompt_then_stop_tracks_turn() {
  _hook_setup
  _event '{"session_id":"s1","hook_event_name":"UserPromptSubmit"}' 1700000000
  _event '{"session_id":"s1","hook_event_name":"Stop"}' 1700000042
  assert_eq '[1700000000,1700000042,false]' "$(_state '[.turn_started_at,.turn_ended_at,.waiting]')"
  rm -rf "$H"
}

test_pre_tool_use_records_tool_and_todos() {
  _hook_setup
  _event '{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"npm test"}}'
  assert_eq '["Bash","npm test"]' "$(_state '[.last_tool,.last_tool_detail]')"
  _event '{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"TodoWrite","tool_input":{"todos":[{"status":"completed"},{"status":"pending"},{"status":"in_progress"}]}}'
  assert_eq '2' "$(_state '.tasks')"
  rm -rf "$H"
}

test_permission_request_sets_waiting_and_post_tool_clears_it() {
  _hook_setup
  _event '{"session_id":"s1","hook_event_name":"PermissionRequest","tool_name":"Bash"}'
  assert_eq '[true,1700000000]' "$(_state '[.waiting,.waiting_since]')"
  _event '{"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Bash"}'
  assert_eq 'false' "$(_state '.waiting')"
  rm -rf "$H"
}

test_precompact_counts_and_clear_resets() {
  _hook_setup
  _event '{"session_id":"s1","hook_event_name":"PreCompact","trigger":"auto"}'
  _event '{"session_id":"s1","hook_event_name":"PreCompact","trigger":"manual"}'
  assert_eq '2' "$(_state '.compactions')"
  _event '{"session_id":"s1","hook_event_name":"SessionStart","source":"clear"}'
  assert_eq '0' "$(_state '.compactions')"
  rm -rf "$H"
}

test_unsafe_session_id_writes_nothing_and_exits_zero() {
  _hook_setup
  _event '{"session_id":"../evil","hook_event_name":"Stop"}'
  assert_status 0 $?
  [ ! -e "$H/evil.json" ] || fail "state written outside the lens dir"
  [ ! -d "$CLAUDE_LENS_DIR" ] || [ -z "$(ls "$CLAUDE_LENS_DIR")" ] || fail "state file created for unsafe id"
  rm -rf "$H"
}

test_malformed_input_exits_zero_silently() {
  _hook_setup
  local err
  err=$(_event 'not json at all' 2>&1)
  assert_status 0 $?
  assert_empty "$err" "hook must stay silent"
  rm -rf "$H"
}
