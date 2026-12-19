# claude-lens

A modular, width-aware status line for [Claude Code](https://claude.ai/code). Shows context window usage, session cost, git branch, model, rate limits, effort mode, and more — auto-compacting when the terminal is narrow.

```
user@host | myproject | main | sonnet | 89k/400k | $1.68 | 51%w | 🔥🤔
```

## Modules

| Module | Full | Compact |
|---|---|---|
| `user_host` | `user@host` | `u@host` |
| `workspace` | `~/dev/myproject` | `myproject` (project root, default) |
| `cwd` | `/home/user/dev/myproject` | `myproject` (current dir, alternative to `workspace`) |
| `git` | `main*` | `main*` |
| `model` | `claude-sonnet-4-6` | `sonnet 4.6` |
| `tokens` | `89k/400k tokens` | `89k/400k` |
| `context_bar` | `▓▓▓░░░░░ 22%` | `22%` |
| `cost` | `~$1.68` | `$1.68` |
| `session_id` | `#d02959` | `#d029` |
| `session_name` | `verify-statusline-modules` | `verify-statusl…` |
| `duration` | `⏱ 1h 05m` | `1h05m` |
| `api_time` | `api 10m 12s` | `api 10m` |
| `lines` | `+120 -37 lines` | `+120-37` |
| `version` | `v2.1.332` | `v2.1` |
| `fast_mode` | `fast` | `⚡` |
| `output_style` | `style: Explanatory` | `Explanatory` |
| `usage` | `~$1.68 · 5h ▓▓░░░░ 32.40% · wk ▓▓▓░░░ 51.00%` | `$1.68 · 5h 32% · wk 51%` |
| `rate_limit` | `▓▓▓░░░ 51.00% week` | `▓▓▓░░░ 51.00%w` |
| `badges` | `high-effort · thinking` | `🔥🤔` |
| `tasks` | `3 tasks` | `3` (hook) |
| `last_tool` | `Bash(npm test)` | `Bash` (hook) |
| `waiting` | `⏸ needs permission 12s` | `⏸ perm` (hook) |
| `compaction` | `2 compactions` | `⟲2` (hook) |
| `last_turn` | `last turn 4m ago` | `4m ago` (hook) |
| `permission` | `plan mode` | `plan` (hook) |
| `alerts` | `ctx 85% · turn 4m · 5h 91%` | same; only what triggered, hidden when nothing did |
| `cache` | `cache 4m` / `cache cold` | `c 4m` (needs `refreshInterval` to tick) |
| `account` | `🏢` (your alias icon) or `me@acme.com · Acme` | `🏢` or `me` |

Modules marked (hook) need the hooks, which the installer sets up.

See [modules.md](modules.md) for the full reference including compact mode options and JSON field names.

## Requirements

- [Claude Code](https://claude.ai/code) CLI
- `jq` (`apt install jq` / `brew install jq`)
- `bash` 3.2 or newer (macOS `/bin/bash` works)
- `jq` 1.6 or newer, `git` 2.11 or newer for the `git` module

## Setup

### 1. Get the files

If you use [agentskills](https://agentskills.io), clone directly into your skills directory:

```bash
git clone https://github.com/hendrik77/claude-lens ~/.claude/skills/claude-lens
```

### 2. Run the installer

```bash
~/.claude/skills/claude-lens/install.sh --dry-run   # show what would change, touch nothing
~/.claude/skills/claude-lens/install.sh
```

The installer copies the scripts to `~/.claude/`, creates `~/.claude/statusline.conf` if you have none, and merges the `statusLine` and `hooks` entries into `~/.claude/settings.json`. It only removes hook entries that run `lens-hook.sh`, keeps everything else, backs up `settings.json` (`settings.json.bak-claude-lens-<time>`) when it changes it, and is safe to re-run. A locally edited `statusline-command.sh` is saved as `statusline-command.sh.bak-<time>` before it is overwritten. A status line that is not claude-lens is left alone unless you pass `--force`. Restart Claude Code afterwards.

Options: `--no-hooks` (status line only), `--refresh-interval N` (seconds, default 5; keeps `last_turn` ticking while idle), `--claude-dir DIR`, `--bin-dir DIR` (symlink the `claude-lens` command into `DIR`), `--force`, `-y`. Remove it again with `install.sh --uninstall` (add `--purge` to also delete your config and the `~/.claude/lens/` state). Needs `jq` 1.6 or newer.

The `claude-lens` command lives in `~/.claude/claude-lens/`. The installer does not touch your `PATH` or shell rc files; add that directory to `PATH` yourself, or use `--bin-dir`.

### Manual install (fallback)

```bash
cp ~/.claude/skills/claude-lens/statusline-command.sh ~/.claude/statusline-command.sh
cp ~/.claude/skills/claude-lens/statusline.conf.example ~/.claude/statusline.conf   # skip if you have one
```

Add to `~/.claude/settings.json`:

```json
{
  "statusLine": {
    "type": "command",
    "command": "bash ~/.claude/statusline-command.sh",
    "refreshInterval": 5
  }
}
```

For the hook-fed modules (`last_tool`, `waiting`, `compaction`, `last_turn`, `permission`, `tasks`) also copy `lens-hook.sh` to `~/.claude/` and merge the `hooks` block from [hooks.json](hooks.json) into `settings.json` by hand. The installer does this for you, including keeping your own hooks.

## Customisation

Edit `~/.claude/statusline.conf`. The `MODULES` line controls which modules appear and in what order. Any module that can't find its data hides silently.

### Themes and colors

```bash
THEME=solarized          # default | mono | solarized | nerd-font
COLOR_GIT="bold magenta" # per-module override: names, attributes, #hex or raw SGR
BAR_FILLED="█"           # bar characters
BAR_WARN=60              # bar turns yellow at 60% ...
BAR_CRIT=90              # ... and red at 90%
NO_EMOJI=1               # text badges (H+T) instead of 🔥🤔
```

`NO_COLOR=1` turns all color off. See [modules.md](modules.md#themes-and-colors) for every option.

See [modules.md](modules.md) for all options.

## Stats

An optional, local-only daily log of your usage. It is off by default.

```sh
./install.sh --stats          # or: claude-lens stats --enable
claude-lens stats             # today; also: yesterday, week, month, 2026-11-29
claude-lens stats week --json
claude-lens stats --disable   # renames stats/ to stats.off/, keeping the logs (--purge deletes them)
```

While `~/.claude/lens/stats/` exists, the hook appends one JSON line per event
(session start/end, turn start/end, tool call, tool failure, compaction) to
`stats/YYYY-MM-DD.jsonl`. It stores event names, tool names, durations and the
session cost, never prompt text or tool input. Files older than
`STATS_RETENTION_DAYS` (environment variable, default 90) are removed when a
session starts. Cost per day is the change in the session's cost, so a session
that runs past midnight is split between the two days. Upgrading from an
earlier release: run `install.sh` again so the `SessionEnd` and
`PostToolUseFailure` hooks are added. With stats on, `COST_SCOPE=day` and `COST_DAILY_BUDGET=10` in the config make the `usage` module show today's cost and colour it against a daily budget (see `modules.md`). Details in `docs/adr/0008-stats-log.md`.

## Preview

See how your config looks in every theme and width before you commit to one:

```sh
claude-lens preview                              # your config, all themes, width 120
claude-lens preview --theme solarized --width 120,60
claude-lens preview --preset all --no-color      # minimal, coder, power-user
claude-lens preview --config none --modules "workspace git model"
claude-lens preview --payload my-payload.json
```

Options: `--theme NAME|all`, `--preset NAME|all`, `--config FILE|none`,
`--payload FILE`, `--width N[,N...]`, `--modules "..."`, `--no-color`
(`NO_COLOR` works too). Each variant is your config plus a `THEME=`, `PRESET=`
and `MODULES=` line appended to a temporary copy, so your `COLOR_*` overrides
still apply. The sample data is `examples/payload.json` with `cwd` set to the
current directory (git shows real data) and `examples/lens-state.json` for the
hook modules. Your config is sourced as is, so a `return` in it is harmless, but an `exit` stops the render and a `readonly THEME` blocks the theme switch. The render runs with a temporary `HOME` (your real `~/.claude/tasks.json` is not read). Nothing is written outside a temp directory. Exit status: 0 ok,
1 bad input (config or payload unreadable), 2 usage error.

## Adding a new module

Define `render_<name>_full()` and `render_<name>_compact()` in `~/.claude/statusline.conf` (not in the script, so upgrades don't overwrite them) and add `<name>` to `MODULES`. A function with a built-in module's name overrides it, and `lens_builtin` returns the built-in text if you only want to wrap it. Names starting with `_` or `lens_` are reserved. See [modules.md](modules.md).

## Development

```bash
bash tests/run.sh            # all tests (golden, unit, installer)
bash tests/run.sh --update   # regenerate goldens after an intended change
bash tests/bashisms.sh       # bash 3.2 / BSD portability lint
```

CI runs the suite on macOS `/bin/bash` 3.2 and Linux bash 5. Design decisions are in [docs/adr](docs/adr), changes in [CHANGELOG.md](CHANGELOG.md).
