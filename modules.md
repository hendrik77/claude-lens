# Status Line Modules Reference

24 available modules. Enable any combination in `statusline.conf` via the `MODULES=` line.

## Module Table

| Module | Full output | Compact output | JSON field | Status |
|---|---|---|---|---|
| `user_host` | `user@host` | `u@host` | `whoami`/`hostname` | ✓ always |
| `cwd` | `/home/user/dev/myproject` | `myproject` | `.cwd` | ✓ confirmed |
| `git` | `main*` | `main*` | git CLI | ✓ script |
| `model` | `claude-sonnet-4-6` | `sonnet 4.6` | `.model.id`, `.model.display_name` | ✓ confirmed |
| `tokens` | `45k/200k tokens` | `45k/200k` | `.context_window.*` | ✓ confirmed |
| `context_bar` | `▓▓▓▓░░░░ 45%` | `45%` | `.context_window.used_percentage` | ✓ confirmed |
| `cost` | `~$1.68` | `$1.68` | `.cost.total_cost_usd` | ✓ confirmed |
| `session_id` | `#d0295978` | `#d029` | `.session_id` | ✓ confirmed |
| `session_name` | `verify-statusline-modules` | `verify-statusl…` | `.session_name` | ✓ confirmed |
| `duration` | `⏱ 1h 05m` | `1h05m` | `.cost.total_duration_ms` | ✓ confirmed |
| `api_time` | `api 10m 12s` | `api 10m` | `.cost.total_api_duration_ms` | ✓ confirmed |
| `lines` | `+120 -37 lines` | `+120-37` | `.cost.total_lines_added`, `.cost.total_lines_removed` | ✓ confirmed |
| `version` | `v2.1.332` | `v2.1` | `.version` | ✓ confirmed |
| `fast_mode` | `fast` | `⚡` | `.fast_mode` | ✓ confirmed |
| `output_style` | `style: Explanatory` | `Explanatory` | `.output_style.name` | ✓ confirmed |
| `permission` | `plan mode` | `plan` | hook: `permission_mode` | ✓ hook |
| `compaction` | `2 compactions` | `⟲2` | hook: `PreCompact` | ✓ hook |
| `last_tool` | `Bash(npm test)` | `Bash` | hook: `PreToolUse` | ✓ hook |
| `waiting` | `⏸ needs permission 12s` | `⏸ perm` | hook: `PermissionRequest`, `Notification` | ✓ hook |
| `last_turn` | `turn 1m` / `last turn 4m ago` | `▶1m` / `4m ago` | hook: `UserPromptSubmit`, `Stop` | ✓ hook |
| `tasks` | `3 tasks` | `3` | hook: `TodoWrite` | ✓ hook |
| `rate_limit` | `▓▓▓░░░ 51.00% week` | `▓▓▓░░░ 51.00%w` | `.rate_limits.*` | ✓ confirmed |
| `badges` | `high-effort · thinking` | `🔥🤔` | `.effort.level`, `.thinking.enabled` | ✓ confirmed |
| `workspace` | `~/dev/myproject` | `myproject` | `.workspace.project_dir` | ✓ confirmed |

Fields verified against a live Claude Code 2.1.332 statusLine payload.

`.permission_mode` is in the payload but stays `null` (even in accept-edits mode), so the `permission` module gets its value from the hook instead. If Claude Code starts filling the payload field, that wins.

The old stub module `response_time` was removed (its field never appeared in the payload). Leaving it in `MODULES` is harmless; unknown modules are skipped. Use `api_time` for time spent waiting on the API. `compaction` is now hook-fed.

Modules marked **✓ hook** need `lens-hook.sh` wired in (see below) and hide until it has recorded something for the current session.

## Compact Mode Options

### USER_HOST_COMPACT
- `short_host` (default) — `u@host` (first char of user, first 4 of hostname)
- `user_only` — `user`
- `initials` — `u@host` (first char of each)

### CWD_COMPACT
- `basename` (default) — `myproject`
- `tilde` — `~/dev/myproject`
- `short` — `~/d/myproject` (first letter of each intermediate directory)

### MODEL_FULL
- `id` (default) — `claude-sonnet-4-6`
- `display_name` — `Sonnet 4.6` (from `.model.display_name`)

### MODEL_COMPACT
- `family_version` (default) — `sonnet 4.6`
- `family` — `sonnet`
- `full` — `claude-sonnet-4-6`
- `display_name` — `Sonnet 4.6`

### SESSION_NAME_MAX
- `16` (default) — compact `session_name` is cut to this many characters with `…`

### TOKENS_COMPACT
- `numbers` (default) — `45k/200k`
- `percent` — `45%`

### CONTEXT_BAR_COMPACT
- `percent` (default) — `45%`
- `bar` — `▓▓░░` (4-char bar, no label)

## context_bar Color Scheme

- Green: < 50% context used
- Yellow: 50–80%
- Red: > 80%


## Hook-fed modules

The status line JSON has no last tool, permission prompt, compaction count or turn timing. `lens-hook.sh` fills the gap: Claude Code runs it on the events in `hooks.json`, and it folds each event into a per-session file:

```
~/.claude/lens/<session_id>.json
```

The status line reads the file matching its own `session_id`, so several sessions side by side each show their own values. Files untouched for 7 days are pruned on the next session start. Set `CLAUDE_LENS_DIR` to store them elsewhere (in both the hook's and the status line's environment).

| Event | Recorded |
|---|---|
| `SessionStart` | clears `waiting`; on `/clear` also resets compactions, last tool and tasks |
| `UserPromptSubmit` | turn start time |
| `PreToolUse` | tool name and a short detail (command, file name, pattern…); open todo count on `TodoWrite` |
| `PostToolUse` | clears `waiting` |
| `PermissionRequest`, `Notification` (`permission_prompt`) | `waiting` and since when |
| `PreCompact` | compaction count, trigger (`auto` / `manual`) |
| `Stop` | turn end time, clears `waiting` |
| every event | `permission_mode` |

The hook prints nothing and always exits 0, so it never blocks a tool, a prompt or a permission decision.

Setup: copy `lens-hook.sh` to `~/.claude/` and merge `hooks.json` into `~/.claude/settings.json` (SKILL.md has a jq one-liner that keeps your own hooks). Restart Claude Code so the hooks load.

### last_tool

`LAST_TOOL_MAX=30` caps the detail in full mode. MCP tools show only their tool name (`mcp__github__get_file_contents` → `get_file_contents`).

### last_turn

While Claude works it shows how long the current turn has run; between turns, how long ago the last one finished. The status line redraws on activity, so add `"refreshInterval": 5` to the `statusLine` block to keep the idle time ticking.

### waiting

Claude Code hides the status line while its own permission prompt is on screen, so you mostly see `waiting` in the moment before or after the prompt, or if something else displays the state file (another pane, a tmux status). It clears as soon as the tool runs, the turn ends, or you submit a new prompt.

### permission

Hidden in `default` mode. Shows `plan mode`, `accept edits`, `auto mode`, `don't ask` or `bypass perms` (red). Updated on every hook event, so it can lag one event behind a mode switch.

### tasks

Counts non-completed todos from the latest `TodoWrite`. If no hook state exists it falls back to `~/.claude/tasks.json` (`{"count": N}`) for setups using the older standalone hook. That older hook read `$CLAUDE_TOOL_INPUT`, which Claude Code does not set (tool input arrives on stdin), so it likely never worked; replace it with `lens-hook.sh`.

## tokens vs context_bar

Both show context usage. Use one or both:
- `tokens` — shows numbers (`45k/200k tokens`), easier to read at a glance
- `context_bar` — shows a visual bar with color warning; good for monitoring fill rate

To use both, include both in MODULES: `MODULES="user_host cwd tokens context_bar ..."`

## RATE_LIMIT_WINDOW

Controls which rate limit window the `rate_limit` module displays:
- `seven_day` (default) — weekly quota usage; resets weekly
- `five_hour` — 5-hour rolling window; useful when you're actively burning quota

Color follows the same green/yellow/red thresholds as `context_bar` (< 50% / 50–80% / > 80%).

## badges module

Shows active mode indicators. Hides entirely when effort is `low` (or absent) and thinking is disabled.

| Condition | Full | Compact |
|---|---|---|
| high effort + thinking | `high-effort · thinking` | `🔥🤔` |
| high effort only | `high-effort` | `🔥` |
| medium effort + thinking | `med-effort · thinking` | `◈🤔` |
| thinking only | `thinking` | `🤔` |

Note: emoji in compact mode are 2 display columns wide but counted as fewer bytes by bash's `${#string}`. Width detection may slightly underestimate line length when badges are in compact mode.

## workspace vs cwd

- `cwd` — tracks wherever you've `cd`'d to inside the session
- `workspace` — always shows the project root (`.workspace.project_dir`)

Use `workspace` instead of `cwd` when you work in subdirectories often and want to see the project name. Use `cwd` when precise location matters.

## cost module — what it shows

The `cost` module displays `.cost.total_cost_usd` — the **cumulative session cost** calculated by Claude Code, not a per-turn estimate. It grows through the conversation.

## Session modules

- `session_name` hides until the session has a name (set with `/rename`).
- `duration` is wall-clock time since the session started; `api_time` is the part spent waiting on API responses (hides at 0).
- `lines` counts lines Claude added and removed this session; hides while both are 0.
- `fast_mode` shows only while fast mode is on.
- `output_style` hides for the `default` style.

## Additional payload fields (not yet modules)

These fields exist in the Claude Code statusLine JSON (2.1.332) but have no module yet. Useful starting points for custom modules:

| Field | Example value | Notes |
|---|---|---|
| `.context_window.remaining_percentage` | `96` | Inverse of `used_percentage` |
| `.context_window.total_output_tokens` | `3` | Output tokens in session |
| `.exceeds_200k_tokens` | `false` | Context past the 200k mark |
| `.rate_limits.*.resets_at` | `1795914000` | Unix time the window resets |
| `.prompt_cache.warm` | `true` | Whether the prompt cache is warm |
| `.prompt_cache.hit_ratio` | `0.4986` | Cache hit ratio |
| `.prompt_cache.expires_at` | `1795913085` | Unix time the cache goes cold |
| `.workspace.added_dirs` | `[]` | Extra directories added with `/add-dir` |
