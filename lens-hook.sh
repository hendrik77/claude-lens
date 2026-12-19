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
# Stats (opt-in, ADR-0008): when the directory $LENS_DIR/stats/ exists, each
# event also appends one JSON line to stats/YYYY-MM-DD.jsonl (local date).
# Lines hold event names, tool names and counters only: no prompt text and no
# tool input. STATS_RETENTION_DAYS (environment, default 90) is applied on
# SessionStart.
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

# Stats are on when the directory exists. COST is the last cost snapshot the
# status line left for this session (hooks never see the cost themselves).
STATS_ON=false COST=""
if [[ -d "$LENS_DIR/stats" ]]; then
  STATS_ON=true
  { read -r COST _ <"$LENS_DIR/$SESSION.cost"; } 2>/dev/null
  case "$COST" in ""|*[!0-9]*) COST="" ;; esac
fi
# today.sum: one line "DAY TOTAL_X100 UPDATED sid=cost ...", the cost of
# the day over all sessions, for the usage module's COST_SCOPE=day.
SUM=""
if [[ "$STATS_ON" == true && -n "$COST" ]]; then
  { IFS= read -r SUM <"$LENS_DIR/stats/today.sum"; } 2>/dev/null
fi
RETAIN=${STATS_RETENTION_DAYS:-90}
case "$RETAIN" in ""|*[!0-9]*|??????*) RETAIN=90 ;; esac

# The event goes in on stdin (it can be large); the old state is small.
# Output lines: local date, retention cutoff date, new state, stats line (empty
# unless stats are on and the event is one we log), today.sum line (empty
# unless stats are on and a cost snapshot exists).
OUT=$(printf '%s' "$INPUT" | jq -cr --argjson now "$NOW" --argjson s "$OLD" \
  --arg sum "$SUM" --argjson stats "$STATS_ON" --argjson cost "${COST:-null}" --argjson retain "$RETAIN" '
  # A short, human-readable hint of what the tool is working on.
  def detail($ev):
    ($ev.tool_input // {}) as $i
    | ( $i.command // $i.file_path // $i.notebook_path // $i.pattern
        // $i.url // $i.query // $i.description // $i.skill // "" )
    | tostring
    | if test("/") and ($i.command == null) then split("/") | last else . end
    | gsub("[\\n\\r\\t]+"; " ")
    | .[0:60];

  def day($t): $t | strflocaltime("%Y-%m-%d");
  # One stats record. Key order is part of the format (schema v1).
  def rec($sid; $ev; $extra):
    {v: 1, ts: $now, ev: $ev, sid: $sid} + $extra
    | if $cost != null and ($ev | IN("session_start", "compact", "turn_end", "session_end"))
      then . + {cost_x100: $cost} else . end;

  . as $ev
  | ($ev.hook_event_name // "") as $e
  | ($ev.session_id // "") as $sid
  | $s as $old
  | ( if $stats then
        ( if $e == "SessionStart" then rec($sid; "session_start"; {src: ($ev.source // "")})
          elif $e == "UserPromptSubmit" then rec($sid; "turn_start"; {})
          elif $e == "PreToolUse" then rec($sid; "tool"; {tool: ($ev.tool_name // "")})
          elif $e == "PostToolUseFailure" then rec($sid; "tool_fail"; {tool: ($ev.tool_name // "")})
          elif $e == "PreCompact" then rec($sid; "compact"; {})
          elif $e == "SessionEnd" then rec($sid; "session_end"; {})
          elif $e == "Stop" and ($old.turn_started_at != null)
               and (($old.turn_ended_at // 0) < $old.turn_started_at)
          then rec($sid; "turn_end"; {dur_s: ([$now - $old.turn_started_at, 0] | max)})
          else null end )
      else null end ) as $line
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
  # Day cost: the session cost minus its cost when the day began (the last
  # cost seen on an earlier day), so a session spanning midnight is split.
  | if $stats and $cost != null then
      day($now) as $d
      | (if (.cost_base.day // "") == $d then .cost_base else {day: $d, v: (.last_cost // 0)} end) as $b
      | .cost_base = $b | .last_cost = $cost
    else . end
  | . as $st
  | ( if $stats and $cost != null then
        day($now) as $d
        | ($st.cost_base.v) as $b
        | (if $cost >= $b then $cost - $b else $cost end) as $c
        | ( ($sum | split(" ")) as $p
            | if ($p | length) >= 3 and $p[0] == $d
              then [$p[3:][] | select(startswith($sid + "=") | not)] else [] end ) as $others
        | ($others + ["\($sid)=\($c)"]) as $ents
        | ([$ents[] | split("=")[1] | tonumber? // 0] | add) as $total
        | ([$d, "\($total)", "\($now)"] + $ents) | join(" ")
      else "" end ) as $sumline
  | (day($now), (try day($now - $retain * 86400) catch ""), $st,
     (if $line == null then "" else ($line | tojson) end), $sumline)
' 2>/dev/null) || exit 0

{
  IFS= read -r DAY
  IFS= read -r CUTOFF
  IFS= read -r NEW
  IFS= read -r LINE
  IFS= read -r NEWSUM
} <<<"$OUT"
[[ -n "$NEW" ]] || exit 0
TMP="$STATE.$$.tmp"
printf '%s\n' "$NEW" >"$TMP" 2>/dev/null && mv -f "$TMP" "$STATE" 2>/dev/null
rm -f "$TMP" 2>/dev/null

if [[ "$STATS_ON" == true ]]; then
  # One append of a short line: O_APPEND keeps concurrent hooks from mixing.
  if [[ -n "$LINE" && "$DAY" == [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] ]]; then
    { printf '%s\n' "$LINE" >>"$LENS_DIR/stats/$DAY.jsonl"; } 2>/dev/null
  fi
  if [[ -n "$NEWSUM" && "$NEWSUM" != "$SUM" ]]; then
    { printf '%s\n' "$NEWSUM" >"$LENS_DIR/stats/today.sum.$$.tmp" &&
      mv -f "$LENS_DIR/stats/today.sum.$$.tmp" "$LENS_DIR/stats/today.sum"; } 2>/dev/null
    rm -f "$LENS_DIR/stats/today.sum.$$.tmp" 2>/dev/null
  fi
  # Retention: file names sort by date, so compare names (no fork).
  if [[ "$EVENT" == "SessionStart" && "$CUTOFF" == [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] ]]; then
    for f in "$LENS_DIR"/stats/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].jsonl; do
      [[ -e "$f" ]] || continue
      d=${f##*/}
      [[ "${d%.jsonl}" < "$CUTOFF" ]] && rm -f "$f" 2>/dev/null
    done
  fi
fi
exit 0
