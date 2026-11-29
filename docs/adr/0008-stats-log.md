# 8. Daily stats log

- Status: accepted
- Date: 2026-11-29

## Context

Users want to know how much they used Claude Code: sessions, turns, tool use,
active time and cost. The status line only sees the current session, and the
hook sees events but never the cost. A log also writes a file on every tool
call and records activity patterns, so it must be the user's choice.

## Decision

- **Opt-in switch = a directory.** Logging is on while `~/.claude/lens/stats/`
  exists. The hook and the status line test it with `-d`, so neither parses
  the config. `install.sh --stats` / `--no-stats` and
  `claude-lens stats --enable` / `--disable` flip it. Disabling renames the
  directory to `stats.off/`, so the history is kept and still readable;
  `--disable --purge` deletes it. If `stats.off/` already exists, the files
  are merged into it without overwriting (a clashing name gets a `.1`, `.2`
  suffix, which the summary ignores) and `stats/` is removed. `--enable` and
  `--disable` take no range and no `--json`.
- **Cost snapshot.** When stats are on, the status line writes
  `lens/<sid>.cost` (`cost_x100 duration_ms lines_added lines_removed`) only
  when the value changed, using builtins (no fork). The hook reads it and puts
  `cost_x100` on `session_start`, `compact`, `turn_end` and `session_end`.
- **Log.** One JSON object per line in `stats/YYYY-MM-DD.jsonl`. The date is
  local time, computed by `strflocaltime` inside the hook's existing jq call,
  which prints the new state and the stats line in one run. The line is
  appended with a builtin `>>`; records are far below 4 KB, so concurrent
  `O_APPEND` writes do not interleave on regular files on local
  filesystems; network filesystems may interleave.
- **Schema v1.** `{"v":1,"ts":epoch,"ev":"session_start|turn_start|turn_end|tool|tool_fail|compact|session_end","sid":"...","tool":"Bash","dur_s":12,"cost_x100":168,"src":"startup"}`
  (fields appear only where they apply). No prompt text and no tool input are
  stored. `turn_end` duration is now minus `turn_started_at`; a second `Stop`
  without a new prompt is not logged again.
- **Events.** `hooks.json` gains `SessionEnd` and `PostToolUseFailure`. The
  installer re-applies `hooks.json` on every run, so existing installs get
  them by running `install.sh` again.
- **Retention.** On `SessionStart` the hook deletes day files older than
  `STATS_RETENTION_DAYS` (environment variable, default 90; more than five digits means 90) by comparing file
  names with the cutoff date. No `find`, no GNU/BSD differences.
- **Summary.** `claude-lens stats [today|yesterday|week|month|YYYY-MM-DD]
  [--json]` runs one jq program. Ranges are computed in jq from a noon
  anchor (`strflocaltime`), so there is no `date -d`. `week` is the last 7
  days and `month` the last 30, both including today.
- **Cost across midnight.** Per session and day, cost is the last
  `cost_x100` of that day minus the last value of any earlier day (0 for a new
  session; if the counter went down within a session, for example after a
  reset, the new value is counted as the day's cost). A session that
  spans midnight is therefore split correctly and never counted twice.
- **Failure is silent.** An unwritable log directory never changes the hook's
  contract: exit 0, no output.

## Consequences

- Nothing is written, and no extra work is done, unless the user opted in.
- The log is local and plain text; users can `rm` or `grep` it.
- Cost resolution is limited to what the status line renders between events;
  the last value before an event is what gets logged.
- `stats.off/` is one more name under `lens/`; uninstall keeps it unless
  `--purge`.
- Cost today / budget in `usage` (T9b) builds on this log.
