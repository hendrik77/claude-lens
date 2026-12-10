# Status Line Modules Reference

25 available modules. Enable any combination in `statusline.conf` via the `MODULES=` line.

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
| `account` | `🏢` or `me@acme.com · Acme` | `🏢` or `me` | `~/.claude.json` `.oauthAccount` | ✓ file |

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

## Themes and colors

### THEME

| Theme | Look |
|---|---|
| `default` | Green user@host, blue path, yellow tokens, green/yellow/red bars (the original look) |
| `mono` | No color. Bold path and user, dim separators and session id; bars go **bold** at WARN and **bold reverse** at CRIT |
| `solarized` | Solarized accent colors on every module (256-color) |
| `nerd-font` | Default colors plus Nerd Font icons on modules, solid `█` bars and glyph badges. Needs a [Nerd Font](https://www.nerdfonts.com) in your terminal |

An unknown theme name falls back to `default`.

### Per-module color overrides

Any `COLOR_<ROLE>=` line in the conf wins over the theme. Roles:

`USER_HOST`, `WORKSPACE`, `CWD`, `GIT`, `MODEL`, `TOKENS`, `COST`, `SESSION_ID`, `SESSION_NAME`, `TASKS`, `BADGES`, `PERMISSION`, `WAITING`, `LAST_TOOL`, `COMPACTION`, `LAST_TURN`, `DURATION`, `API_TIME`, `LINES_ADDED`, `LINES_REMOVED` (the two halves of `lines`), `VERSION`, `FAST_MODE`, `OUTPUT_STYLE`, `ACCOUNT` (when no alias color is set), `SEPARATOR`, plus the bar levels `OK`, `WARN`, `CRIT` (used by `context_bar` and `rate_limit`; `permission` also uses `CRIT` for bypass mode).

A color spec is space-separated words, combined in order:

| Word | Example |
|---|---|
| color name | `red`, `green`, `blue`, `cyan`, `magenta`, `yellow`, `white`, `black`, `gray` |
| bright color | `bright_red`, `bright_blue`, … |
| background | `on_red`, `on_blue`, … |
| attribute | `bold`, `dim`, `italic`, `underline`, `reverse` |
| hex (truecolor) | `#268bd2` |
| raw SGR | `01;32`, `38;5;136` |
| no color | `none` or an empty string |

```bash
COLOR_GIT="bold magenta"
COLOR_COST="#d33682"
COLOR_CRIT="bold reverse red"
COLOR_USER_HOST=""          # plain text
```

Setting `NO_COLOR` (see [no-color.org](https://no-color.org)) in the environment or the conf turns off all color.

### Bars and thresholds

| Setting | Default | Meaning |
|---|---|---|
| `BAR_FILLED` | `▓` (`█` in nerd-font) | Character for the used part |
| `BAR_EMPTY` | `░` | Character for the free part |
| `BAR_WARN` | `50` | From this % the bar uses the `WARN` color |
| `BAR_CRIT` | `80` | From this % the bar uses the `CRIT` color |

Below `BAR_WARN` the bar uses `OK`. Applies to `context_bar` and `rate_limit`.

### Icons and emoji

- `ICONS=nerd` adds Nerd Font icons before `user_host`, `workspace`/`cwd`, `git`, `model`, `tokens` and `tasks`, and swaps the emoji in `badges`, `waiting`, `duration` and `fast_mode` for Nerd Font glyphs. The `nerd-font` theme turns it on; set `ICONS=none` to keep the theme's colors without icons.
- `NO_EMOJI=1` makes compact badges plain text: `H` (high effort), `M` (medium), `T` (thinking), joined like `H+T`. It also replaces `⏸` in `waiting` with `!`, drops `⏱` from `duration`, and shows `fast_mode` compact as `F`. Useful when your terminal renders emoji badly, and it keeps the width calculation exact.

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

Color follows the same `OK`/`WARN`/`CRIT` thresholds as `context_bar` (`BAR_WARN`, `BAR_CRIT`; default < 50% / 50–80% / ≥ 80%).

## badges module

Shows active mode indicators. Hides entirely when effort is `low` (or absent) and thinking is disabled.

| Condition | Full | Compact |
|---|---|---|
| high effort + thinking | `high-effort · thinking` | `🔥🤔` |
| high effort only | `high-effort` | `🔥` |
| medium effort + thinking | `med-effort · thinking` | `◈🤔` |
| thinking only | `thinking` | `🤔` |

With `NO_EMOJI=1` the compact column reads `H+T`, `H`, `M+T`, `T`. With `ICONS=nerd` it uses Nerd Font fire and lightbulb glyphs.

Note: emoji in compact mode are 2 display columns wide but counted as fewer bytes by bash's `${#string}`. Width detection may slightly underestimate line length when badges are in compact mode. Set `NO_EMOJI=1` to avoid this.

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

## account module

Shows which Claude login is active, so you can tell a private subscription from a work account at a glance. The status line payload doesn't include the account, so the module reads `.oauthAccount` from `~/.claude.json` (or `$CLAUDE_CONFIG_DIR/.claude.json` when you keep accounts in separate config dirs; `ACCOUNT_FILE` overrides the path). The parsed values are cached in `~/.claude/lens/` and only re-read when the file changes.

Without an alias, full mode shows the email plus the organization name (`me@acme.com · Acme Corp`); the auto-generated "…'s Organization" of a personal account is left out. Compact mode shows the part before the `@`. If you're not logged in with a Claude account but `ANTHROPIC_API_KEY` is set, it shows `api key`; otherwise it hides.

### ACCOUNT_ALIASES

Give each account your own name, color and icon. One rule per line, `pattern = Label | color | icon`, first match wins:

```bash
ACCOUNT_ALIASES="
  me@gmail.com   = Private | green     | 🏠
  *@acme.com     = Work    | bold blue | 🏢
  org:Acme*      = Work    | bold blue
"
```

- The pattern is a shell glob, tested against the email, the organization name and the organization id.
- `org:` limits the pattern to the organization name.
- The color uses the same words as `COLOR_*` and wins over `COLOR_ACCOUNT`. Leave it out to use the theme color.
- `# ` (hash and a space) starts a comment, so hex colors like `#268bd2` still work.

- The icon is optional. Without one, a label that starts with an emoji (`🏠 Private`) uses that emoji as its icon.

With an alias that has an icon, both modes show just the icon (`🏢`), uncolored, so it takes two columns. Without an icon they show the label. Set `ACCOUNT_FULL=label_email` for `Work (me@acme.com)` or `ACCOUNT_FULL=label` for `Work` in full mode.

| Setting | Values | Default |
|---|---|---|
| `ACCOUNT_FULL` | `icon`, `label_email`, `label`, `email`, `email_org`, `org`, `name`, `user` | `icon` |
| `ACCOUNT_COMPACT` | `user`, `email`, `org`, `name` (used when no alias matches) | `user` |
| `ACCOUNT_MAX` | compact length limit without an alias | `16` |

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
