#!/usr/bin/env bash
# claude-lens hook: records session events for the status line.
#
# Wire it to the hook events listed in hooks.json. Claude Code passes the event
# as JSON on stdin; this script folds it into a small per-session state file:
#
#   ~/.claude/lens/<session_id>.json
#
# which statusline-command.sh reads for the last_tool, waiting, compaction,
# last_turn, permission and tasks modules.
#
# The hook never prints anything and always exits 0, so it can't block or
# change what Claude Code does.

command -v jq >/dev/null 2>&1 || exit 0

LENS_DIR="${CLAUDE_LENS_DIR:-$HOME/.claude/lens}"
INPUT=$(cat)

IFS=$'\x1f' read -r SESSION EVENT < <(printf '%s' "$INPUT" |
  jq -r '[.session_id // "", .hook_event_name // ""] | join("\u001f")' 2>/dev/null)
# Only allow plain ids so the session can't steer the file path. The letters
# are spelled out: [A-Za-z] ranges depend on the locale in some shells.
[[ -n "$SESSION" && "$SESSION" != *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-]* ]] || exit 0

mkdir -p "$LENS_DIR" 2>/dev/null || exit 0
STATE="$LENS_DIR/$SESSION.json"
# CLAUDE_LENS_NOW (epoch seconds) is a test hook; it must be a plain number.
NOW=${CLAUDE_LENS_NOW:-}
case "$NOW" in ""|*[!0-9]*) NOW=$(date +%s) ;; esac

# Drop state left behind by sessions untouched for a week.
if [[ "$EVENT" == "SessionStart" ]]; then
  find "$LENS_DIR" -maxdepth 1 -name '*.json' -mtime +7 -delete 2>/dev/null
fi

OLD='{}'
[[ -s "$STATE" ]] && OLD=$(cat "$STATE" 2>/dev/null)
printf '%s' "$OLD" | jq -e 'type == "object"' >/dev/null 2>&1 || OLD='{}'

# The event goes in on stdin (it can be large); the old state is small.
NEW=$(printf '%s' "$INPUT" | jq -c --argjson now "$NOW" --argjson s "$OLD" '
  # A short, human-readable hint of what the tool is working on.
  def detail($ev):
    ($ev.tool_input // {}) as $i
    | ( $i.command // $i.file_path // $i.notebook_path // $i.pattern
        // $i.url // $i.query // $i.description // $i.skill // "" )
    | tostring
    | if test("/") and ($i.command == null) then split("/") | last else . end
    | gsub("[\\n\\r\\t]+"; " ")
    | .[0:60];

  . as $ev
  | ($ev.hook_event_name // "") as $e
  | $s
  | .updated_at = $now
  | if ($ev.permission_mode // "") != "" then .permission_mode = $ev.permission_mode else . end

  | if $e == "SessionStart" then
      # /clear starts a fresh conversation in the same session, so reset it.
      # startup, resume and compact keep what the session already recorded.
      .waiting = false
      | if ($ev.source // "") == "clear" then
          .compactions = 0 | del(.last_tool, .last_tool_detail, .last_tool_at, .tasks)
        else . end

    elif $e == "UserPromptSubmit" then
      .turn_started_at = $now | .waiting = false

    elif $e == "PreToolUse" then
      .last_tool = ($ev.tool_name // "")
      | .last_tool_detail = detail($ev)
      | .last_tool_at = $now
      | if ($ev.tool_name // "") == "TodoWrite" then
          .tasks = ([($ev.tool_input.todos // [])[] | select(.status != "completed")] | length)
        else . end

    elif $e == "PostToolUse" or $e == "PostToolUseFailure" then
      # The tool ran, so any permission prompt for it has been answered.
      .waiting = false

    elif $e == "PermissionRequest" then
      .waiting = true | .waiting_since = $now | .waiting_tool = ($ev.tool_name // "")

    elif $e == "Notification" then
      if ($ev.notification_type // "") == "permission_prompt"
         or (($ev.notification_type // "") == "" and (($ev.message // "") | test("permission"; "i")))
      then
        if ($s.waiting // false) then . else .waiting = true | .waiting_since = $now end
      else . end

    elif $e == "PreCompact" then
      .compactions = (($s.compactions // 0) + 1)
      | .last_compact_trigger = ($ev.trigger // "")
      | .last_compact_at = $now

    elif $e == "Stop" then
      .turn_ended_at = $now | .waiting = false

    else . end
' 2>/dev/null) || exit 0

[[ -n "$NEW" ]] || exit 0
TMP="$STATE.$$.tmp"
printf '%s\n' "$NEW" >"$TMP" 2>/dev/null && mv -f "$TMP" "$STATE" 2>/dev/null
rm -f "$TMP" 2>/dev/null
exit 0
