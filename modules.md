# Status Line Modules Reference

25 available modules. Enable any combination in `statusline.conf` via the `MODULES=` line.

## Module Table

| Module | Full output | Compact output | JSON field | Status |
|---|---|---|---|---|
| `user_host` | `user@host` | `u@host` | `$USER`/`$HOSTNAME` (`whoami`/`hostname` as fallback) | ✓ always |
| `cwd` | `/home/user/dev/myproject` | `myproject` | `.cwd` | ✓ confirmed |
| `git` | `main* ↑2↓1` | `main*↑2↓1` | git CLI | ✓ script |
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
| `usage` | `~$1.68 · 5h ▓▓░░░░ 32.40% · wk ▓▓▓░░░ 51.00%` | `$1.68 · 5h 32% · wk 51%` | `.cost.*`, `.rate_limits.*` | ✓ confirmed |
| `badges` | `high-effort · thinking` | `🔥🤔` | `.effort.level`, `.thinking.enabled` | ✓ confirmed |
| `workspace` | `~/dev/myproject` | `myproject` | `.workspace.project_dir` | ✓ confirmed |
| `alerts` | `ctx 85% · turn 4m · 5h 91% · cache 40s` | same | `.context_window`, `.rate_limits.*`, `.cost`, `.prompt_cache.*`, hook turn state | ✓ derived |
| `cache` | `cache 4m` / `cache cold` | `c 4m` / `c cold` | `.prompt_cache.warm`, `.prompt_cache.expires_at` | ✓ needs `refreshInterval` |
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

## git module

Shows the branch (the short sha when HEAD is detached), `*` when the working tree has changes (untracked files included), and `↑N↓M` when ahead of or behind the upstream. A clean repo that is in sync shows just the branch; outside a repo the module is hidden. One `git status --porcelain=v2 --branch` runs per refresh, with `GIT_OPTIONAL_LOCKS=0` and `-c core.fsmonitor=false`, so the status line never takes the index lock or runs a repo's fsmonitor hook.

| Key | Default | Meaning |
|---|---|---|
| `GIT_CACHE_TTL` | `5` | seconds a result is reused; `0` turns the cache off. Global config only |
| `GIT_UNTRACKED` | `1` | `0` ignores untracked files (`-uno`; faster in big trees) |
| `GIT_AHEAD_BEHIND` | `1` | `0` hides `↑`/`↓` (the v1.0 output) |
| `GIT_DIRTY_SYMBOL` | `*` | |
| `GIT_AHEAD_SYMBOL` | `↑` | |
| `GIT_BEHIND_SYMBOL` | `↓` | |
| `GIT_BRANCH_MAX` | `24` | compact mode only; longer names are cut to fit with `…`; `0` = no limit |

`COLOR_GIT_DIRTY` colours the dirty marker and the ahead/behind part; if it is not set, the `GIT` colour is used for the whole module. Setting it to an empty string leaves that part uncoloured.

The result is cached in `~/.claude/lens/cache/git-<hash of cwd>` (see ADR-0007) and dropped early when the repo's `index`, `HEAD`, `logs/HEAD` or `FETCH_HEAD` is newer than the cache file, so commits, `git add` and fetches show immediately. Plain edits to tracked files show after at most `GIT_CACHE_TTL` seconds. In a linked worktree a `git fetch` is seen after the TTL (FETCH_HEAD lives in the main repo). "Not a repo" is cached too.

## Presets

`PRESET=minimal|coder|power-user` (`power_user` also works) picks a ready-made
setup. An unknown or empty name means no preset. A preset only fills settings
your config leaves empty or unset, so anything you set yourself wins, and the
preset wins over the built-in defaults. A `COLOR_<ROLE>` you declare (even as
`""`) always beats the theme and preset.

| Preset | Settings |
|---|---|
| `minimal` | `MODULES="workspace model context_bar"` |
| `coder` | `MODULES="workspace git model context_bar cost lines last_tool"`, `TOKENS_COMPACT=percent` |
| `power-user` | `MODULES="workspace git model context_bar cost rate_limit duration lines badges tasks last_tool last_turn waiting compaction permission"`, `SECOND_LINE_BREAK=7`, `RATE_LIMIT_DECIMALS=0` |

Preset contents may change in minor releases; pin `MODULES` if you need a fixed list.

`MODULES_ADD="a b"` appends modules to, and `MODULES_REMOVE="a b"` removes
modules from, whichever `MODULES` list is in effect (yours, the preset's or the
default). Removal runs first; a module already in the list is not added twice.

`install.sh --preset NAME` writes `PRESET=NAME` into the starter config (only
when no config exists yet).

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

`USER_HOST`, `WORKSPACE`, `CWD`, `GIT`, `MODEL`, `TOKENS`, `COST`, `SESSION_ID`, `SESSION_NAME`, `TASKS`, `BADGES`, `PERMISSION`, `WAITING`, `LAST_TOOL`, `COMPACTION`, `LAST_TURN`, `DURATION`, `API_TIME`, `LINES_ADDED`, `LINES_REMOVED` (the two halves of `lines`), `VERSION`, `FAST_MODE`, `OUTPUT_STYLE`, `CACHE` (the `cache` module), `ACCOUNT` (the `account` module, when no alias color is set), `SEPARATOR`, `GIT_DIRTY` (marker and ahead/behind of `git`; falls back to `GIT`), plus the bar levels `OK`, `WARN`, `CRIT` (used by `context_bar`, `rate_limit`, `usage` and `cost` with thresholds; `permission` also uses `CRIT` for bypass mode).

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

## Contextual visibility (`*_SHOW_AT`)

A module can stay hidden until it matters. A hidden module leaves no separator. Default: unset or `0` = always shown (same output as v1.2). A value that is not a number is ignored (always shown). The check is `metric >= threshold`, so the exact value shows the module.

| Key | Unit | Metric |
|---|---|---|
| `CONTEXT_BAR_SHOW_AT` | % | context used (rounded, as displayed) |
| `TOKENS_SHOW_AT` | % | the same context percentage |
| `RATE_LIMIT_SHOW_AT` | % | the highest of the windows `RATE_LIMIT_WINDOW` selects (`both` and `max`: the larger; unrounded, so 41.6 shows at 42 only when it reaches 42.0) |
| `COST_SHOW_AT` | USD, e.g. `0.50` | session cost, compared in cents (digits beyond cents are ignored) |
| `LAST_TURN_SHOW_AT` | seconds | the running turn; see below |

`LAST_TURN_SHOW_AT=N` (N > 0): `last_turn` shows only **while Claude is working** (hook state: turn started after the last stop) and the turn has run for at least N seconds. Between turns, and with no hook state, it is hidden. Use `refreshInterval` to see it appear mid-turn. The `*_SHOW_AT` keys are global-only: a per-project file cannot set them (hiding the bar or cost is a way to hide warnings).

## alerts module

Shows only what has triggered, joined by ` · `, each item in `WARN` or `CRIT` colour; renders nothing (no separator either) when nothing fired. Items, in order:

| Item | Shows when | Defaults (`WARN` / `CRIT`) |
|---|---|---|
| `ctx 85%` | context % >= `ALERT_CONTEXT` | 70 / `ALERT_CONTEXT_CRIT` 90 |
| `turn 4m` | a turn is running >= `ALERT_TURN_SECS` seconds | 120 / `ALERT_TURN_SECS_CRIT` 600 |
| `5h 91%` or `7d 91%` | the higher of the two windows >= `ALERT_RATE` | 80 / `ALERT_RATE_CRIT` 95 |
| `cost $4.20` | cost >= `ALERT_COST` (USD) | unset (off) / `ALERT_COST_CRIT` unset |
| `cache 40s` | prompt cache warm and <= `ALERT_CACHE_SECS` left | 60 / `ALERT_CACHE_SECS_CRIT` 15 (CRIT at or below) |
| `>200k` | `.exceeds_200k_tokens` is true | always WARN |

Setting a warn threshold to `0` turns that item off; a `_CRIT` of `0` or unset means it never goes CRIT. The turn item needs the hook state; the cache item needs `.prompt_cache` in the payload. The `ALERT_*` thresholds are global-only (a project cannot raise them to silence alerts), and a project `MODULES` cannot drop `alerts` if your effective list has it. Items are joined by ` · ` (fixed, painted with `SEPARATOR`).

## cache module

`cache 4m` while the prompt cache is warm (time left until `.prompt_cache.expires_at`, epoch seconds; milliseconds are accepted), `cache cold` when `.prompt_cache.warm` is false or the expiry has passed, `cache warm` if only the flag is known. Hidden when the payload has no `prompt_cache`. The countdown only moves when the status line redraws, so set `"refreshInterval": 5` in the `statusLine` block of `settings.json` (`install.sh --refresh-interval N` does this).

## tokens vs context_bar

Both show context usage. Use one or both:
- `tokens` — shows numbers (`45k/200k tokens`), easier to read at a glance
- `context_bar` — shows a visual bar with color warning; good for monitoring fill rate

To use both, include both in MODULES: `MODULES="user_host cwd tokens context_bar ..."`

## cost, rate_limit and usage

| Key | Default | Meaning |
|---|---|---|
| `COST_WARN`, `COST_CRIT` | unset | USD, e.g. `1.50`. Set either and `cost` (and the cost part of `usage`) is painted `OK`/`WARN`/`CRIT` instead of `COST`. A cost at or above the value counts (compared in cents), so `COST_CRIT=0` is always `CRIT`. Invalid values (`abc`, `1e3`, `1,5`, negative) are ignored. |
| `COST_SCOPE` | `session` | `session` (unchanged) or `day`. With `day`, the **`usage`** module (not `cost`) shows today's cost over all sessions, `~$2.30 today` (compact `$2.30/d`), read from `stats/today.sum`. It needs stats to be on (see README "Stats"). When stats are off, the file is missing or malformed, or it is from another day (it is only updated by hook events), `usage` falls back to the session cost and shows no `today` label. |
| `COST_DAILY_BUDGET` | unset | USD per day, with `COST_SCOPE=day`. The day cost is painted `OK`/`WARN`/`CRIT` against it instead of `COST_WARN`/`COST_CRIT`. Invalid or zero values are ignored. |
| `COST_BUDGET_WARN`, `COST_BUDGET_CRIT` | `80`, `100` | Percent of `COST_DAILY_BUDGET` at which the colour turns `WARN` / `CRIT` (at or above counts). |
| `RATE_WARN`, `RATE_CRIT` | `BAR_WARN`, `BAR_CRIT` | Whole percents; compared against the rounded percent (`79.5` counts as `80`), at or above the value counts. Invalid values fall back to the bar thresholds. |
| `RATE_LIMIT_WINDOW` | `seven_day` | `seven_day`, `five_hour`, `both` (5h first, then week, joined by ` · `) or `max` (the higher window; a tie shows the week). Applies to `rate_limit` only. |
| `RATE_LIMIT_RESET` | `0` | Accepts `1`, `true`, `yes`, `on` (anything else is off). Adds a countdown such as `↻2h10m` (`↻3d` from one day up). `resets_at` values above 1e11 are read as milliseconds. Hidden when `resets_at` is missing, invalid, not in the future or more than 400 days away. |
| `RATE_LIMIT_DECIMALS` | `2` | `0`, `1` or `2` decimals (`51%`, `51.0%`, `51.00%`). Other values mean `2`. The `power-user` preset sets `0`. |

Defaults render exactly as v1.1. With `RATE_LIMIT_WINDOW=five_hour` the compact label stays `w` as before; `both` and `max` use `5h` and `w`.

### usage module

One module for cost and quota, each part painted by its own level and hidden when its data is absent, so API-key users (no `rate_limits`) see only the cost:

- compact: `$1.68 · 5h 32% · wk 51%` (whole percents)
- full: `~$1.68 · 5h ▓▓░░░░ 32.40% · wk ▓▓▓░░░ 51.00%` (bars, `RATE_LIMIT_DECIMALS` decimals)

`usage` always shows both windows and ignores `RATE_LIMIT_WINDOW`. `RATE_LIMIT_RESET=1` appends the countdown to each window. Use `usage` instead of `cost rate_limit`, not next to them.

## RATE_LIMIT_WINDOW

Controls which rate limit window the `rate_limit` module displays:
- `seven_day` (default) — weekly quota usage; resets weekly
- `five_hour` — 5-hour rolling window; useful when you're actively burning quota
- `both` — both windows
- `max` — whichever is higher

Color follows `RATE_WARN`/`RATE_CRIT` (default `BAR_WARN`/`BAR_CRIT`; < 50% / 50–80% / ≥ 80%).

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

## Custom modules and overrides

Write a module as two functions in `~/.claude/statusline.conf` (the config is sourced before the line is drawn, so it survives upgrades of `statusline-command.sh`). Each prints its text to stdout; printing nothing hides the module. Then add the name (lower case letters and `_`) to `MODULES`:

```bash
MODULES="workspace git branch_age cost"

render_branch_age_full()    { printf '%s' "$(paint GIT "3d old")"; }
render_branch_age_compact() { printf '3d'; }
```

A function named like a built-in **replaces** the built-in module of that name (new in 1.1; in 1.0 the built-in always won):

```bash
# cost with a rounded dollar sign, but only above 1 dollar
render_cost_full() { [[ -n "$COST_USD" ]] && printf '%s' "$(paint COST "$$ ${COST_USD%.*}")"; }
# keep the built-in text and wrap it
render_git_full() { printf '(%s)' "$(lens_builtin git full)"; }
```

Helpers for these functions: `paint ROLE TEXT` (color by role, plain when the role has none), `icon NAME` (Nerd Font icon when `ICONS=nerd`), `glyph NAME` (`pause`, `clock`, `bolt`), `strip_ansi TEXT` and `lens_builtin MODULE MODE` (the built-in rendering). The payload variables are set when the functions run: `CWD`, `MODEL`, `MODEL_NAME`, `COST_USD`, `SESSION`, `VERSION`, and so on (see the jq list in `statusline-command.sh`). Whole-number forms are also available: `CONTEXT_PCT_I`, `TOKENS_USED_I`, `TOKENS_MAX_I`, `DURATION_MS_I`, `API_DURATION_MS_I`, and hundredths `COST_X100`, `RATE_5H_X100`, `RATE_7D_X100`. Use these for arithmetic: they never contain exponents or decimals, and bash arithmetic does not depend on the locale.

Notes: the config is sourced at top level when the script runs, so `declare`, `typeset` and `export` in it behave as in 1.0. `render_*` errors are discarded. Names starting with `_` or `lens_` belong to the script and are reserved: do not define functions or variables with those prefixes. A config that defines `main`, `paint`, `icon` or `glyph` only changes what its own functions see; rendering does not use them.

## Per-project config

Opt in with `PROJECT_CONFIG=1` in the **global** `~/.claude/statusline.conf` (default off). The status line then reads `<project>/.claude/statusline.conf` and `<project>/.claude/statusline.local.conf` (the second wins; keep it out of git), where `<project>` is the payload's `workspace.project_dir`, else the current directory. Order: built-in < preset < global < project < project-local.

These files are **not run as bash**. They are parsed line by line: `KEY=value`, `KEY="value"` or `KEY='value'` (optionally after `export`), `#` comments, CRLF fine. `$(...)`, backticks and `$VAR` stay literal text. Only the first 200 lines are read; the file must be a regular file (no symlink, FIFO or device). Control characters are removed from values and a value that does not fit its type is ignored.

Allowed keys: `MODULES`, `MODULES_ADD`, `MODULES_REMOVE`, `PRESET`, `SEPARATOR`, `MAX_WIDTH`, `SECOND_LINE_BREAK`, the `*_COMPACT`/`MODEL_FULL`/`*_MAX` options, `ACCOUNT_FULL`, `THEME`, `ICONS`, `NO_EMOJI`, `BAR_FILLED`, `BAR_EMPTY` and `COLOR_<ROLE>` except `PERMISSION`, `WAITING`, `OK`, `WARN`, `CRIT`. Not allowed: `PROJECT_CONFIG`, `BAR_WARN`, `BAR_CRIT`, `COST_WARN`, `COST_CRIT`, `COST_SCOPE`, `COST_DAILY_BUDGET`, `COST_BUDGET_*`, `RATE_WARN`, `RATE_CRIT`, `*_SHOW_AT`, `ALERT_*`, `CLAUDE_LENS_*`, `ACCOUNT_ALIASES` (identities stay in your global config), anything ending `_DIR`/`_PATH`/`_FILE` (so `ACCOUNT_FILE` too), `GIT_CACHE_*`, `STATS_*`, custom `render_*` functions and any key not in this list. A project `MODULES` is deduplicated and limited to 32 entries, and it cannot hide `permission`, `waiting` or `alerts`: if your effective list (default, preset and your own config, including your `MODULES_ADD`/`MODULES_REMOVE`) has them, they are appended again when a project file drops them. A project `MODULES_ADD`/`MODULES_REMOVE` replaces yours rather than adding to it. Enable the feature only for repositories you are willing to let restyle your status line. See `docs/adr/0004-config-layering-and-trust.md`.

## Environment variables for tests and tools

| Variable | Meaning | Default |
|---|---|---|
| `CLAUDE_LENS_CONF` | Path of the global config | `~/.claude/statusline.conf` |
| `CLAUDE_LENS_DIR` | Hook state directory | `~/.claude/lens` |
| `CLAUDE_LENS_CACHE` | Cache directory (used by later modules) | `$CLAUDE_LENS_DIR/cache` |
| `CLAUDE_LENS_WIDTH` | Forces the line width in characters; beats `tput` and `COLUMNS` | terminal width, then `COLUMNS`, then `MAX_WIDTH` |
| `CLAUDE_LENS_NOW` | Epoch seconds used for ages (also read by `lens-hook.sh`) | the current time |
| `NO_COLOR` | Any value disables all color, in the environment or in the config | unset |

`statusline-command.sh` can be sourced as a library (it prints and reads nothing until `main` is called; it runs `main` only when executed), which is how the tests and the preview tool use it.

## account module

Shows which Claude login is active, so you can tell a private subscription from a work account at a glance. The status line payload doesn't include the account, so the module reads `.oauthAccount` from `~/.claude.json` (or `$CLAUDE_CONFIG_DIR/.claude.json` when you keep accounts in separate config dirs; `ACCOUNT_FILE` overrides the path). The parsed values are cached in the lens cache directory (`~/.claude/lens/cache`, see `CLAUDE_LENS_CACHE`) and only re-read when the file is newer than the cache.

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
