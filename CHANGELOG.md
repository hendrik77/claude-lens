# Changelog

All notable changes to claude-lens are documented here.
The format follows [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/),
and the project uses [Semantic Versioning](https://semver.org/) as defined in
[ADR 0005](docs/adr/0005-compatibility-policy.md).

## [Unreleased]

## [1.4.0] - 2026-11-29

Stats release. Everything here is opt-in, and default output is unchanged.

### Added
- Daily stats log: run `install.sh --stats` or `claude-lens stats --enable`, and the hooks append one JSON line per event to `~/.claude/lens/stats/YYYY-MM-DD.jsonl`. Each line holds the session start, turn start and end, tool use and failure, compaction, session end, durations and the cost snapshot. Prompt text, tool input and file paths are never logged. Old files are pruned after `STATS_RETENTION_DAYS` (90) days ([ADR 0008](docs/adr/0008-stats-log.md)).
- `claude-lens stats [today|yesterday|week|month|YYYY-MM-DD] [--json]` shows sessions, turns, the top 5 tools, failures, compactions, active time, average and longest turn, and cost. Sessions that run past midnight are split per day. Turn logging on or off with `--enable` and `--disable [--purge]`. `--disable` keeps the logs in `stats.off/`.
- `usage` can show today's cost across all sessions (`COST_SCOPE=day`, e.g. `~$2.30 today`) and colour it against `COST_DAILY_BUDGET` at `COST_BUDGET_WARN`/`COST_BUDGET_CRIT` percent (80/100). This needs stats on, and it falls back to the session cost otherwise.
- `install.sh --stats` / `--no-stats`.
- `account` module (merged from main): shows which Claude login is active, read from `.oauthAccount` in `~/.claude.json`, with `ACCOUNT_FULL`/`ACCOUNT_COMPACT`/`ACCOUNT_MAX`, `ACCOUNT_ALIASES` (label, colour, icon per account), the `ACCOUNT` colour role and an `ANTHROPIC_API_KEY` fallback. It caches the parsed file in `$CLAUDE_LENS_CACHE`, so a cache hit forks nothing.

### Changed
- `hooks.json` also wires `SessionEnd` and `PostToolUseFailure`.

### Upgrade notes
- Re-run `install.sh` to add the two new hook events. Stats stay off until you enable them.

## [1.3.0] - 2026-11-29

Modules release. Default output only gains information: ahead/behind counts on `git`.

### Added
- `usage` module: session cost plus 5-hour and weekly quota, e.g. `$1.68 · 5h 32% · wk 51%`. Each part is coloured by its own level, and parts without data hide (API-key users see only the cost).
- Cost and rate-limit warnings: `COST_WARN`/`COST_CRIT` (USD) and `RATE_WARN`/`RATE_CRIT` (%, default `BAR_WARN`/`BAR_CRIT`) colour the values `OK`/`WARN`/`CRIT`. `RATE_LIMIT_WINDOW` accepts `both` and `max`. `RATE_LIMIT_RESET=1` shows a reset countdown (`↻2h10m`). `RATE_LIMIT_DECIMALS` sets the precision.
- Contextual visibility: `CONTEXT_BAR_SHOW_AT`, `TOKENS_SHOW_AT`, `RATE_LIMIT_SHOW_AT`, `COST_SHOW_AT` and `LAST_TURN_SHOW_AT` hide a module until it crosses the threshold (default 0 = always shown).
- `alerts` module: shows only what needs attention, e.g. `ctx 85% · turn 4m · 5h 91% · cache 40s · >200k`. Thresholds are set with `ALERT_*`, and it renders nothing when all is fine.
- `cache` module: prompt cache warm/cold and time to expiry (needs `refreshInterval` in settings to tick).
- `git` settings: `GIT_CACHE_TTL` (5 s), `GIT_UNTRACKED`, `GIT_AHEAD_BEHIND`, `GIT_DIRTY_SYMBOL`, `GIT_AHEAD_SYMBOL`, `GIT_BEHIND_SYMBOL`, `GIT_BRANCH_MAX`, and colour role `GIT_DIRTY` ([ADR 0007](docs/adr/0007-git-status-cache.md)).

### Changed
- `git` runs a single `git status --porcelain=v2` and caches the result, so a cache hit runs no git at all. It shows `↑N↓M` when ahead or behind (`GIT_AHEAD_BEHIND=0` restores the 1.2 output), and a detached HEAD shows the short commit id instead of `HEAD`.
- The `power-user` preset shows rate limits as whole percents (`RATE_LIMIT_DECIMALS=0`).

### Security
- The repository's fsmonitor hook is never run by the status line.
- Project config files cannot change warning thresholds (`*_WARN`, `*_CRIT`, `ALERT_*`, `*_SHOW_AT`) or drop the `alerts` module.

## [1.2.0] - 2026-11-29

Configuration release. Without the new keys, output is the same as 1.1.

### Added
- Presets: `PRESET=minimal|coder|power-user` (`power_user` works too) fills in a module list and layout. Anything you set yourself wins. `install.sh --preset NAME` writes it into the starter config.
- `MODULES_ADD` / `MODULES_REMOVE` adjust whichever module list is in effect.
- `claude-lens preview`: renders your status line for every theme, preset and width side by side from sample data (`examples/`). It never writes outside a temp directory.
- Opt-in per-project config: with `PROJECT_CONFIG=1` in your global config, `<project>/.claude/statusline.conf` and `statusline.local.conf` are read. They are parsed as data, never executed. Only display keys are accepted, values must be valid UTF-8 without control characters, and a project can't hide the `permission`/`waiting` modules. Order: built-in < preset < global < project < project-local ([ADR 0004](docs/adr/0004-config-layering-and-trust.md)).

### Security
- Project config files reject symlinks, FIFOs and devices, lines over 1024 bytes, more than 200 lines, C0/C1 control bytes and malformed UTF-8. That rules out terminal escape injection such as OSC 52.

## [1.1.0] - 2026-11-29

Foundation release: tests and CI, macOS fixes, a faster renderer and an installer.
Existing `statusline.conf` files and `settings.json` entries keep working.

### Added
- `install.sh`: installs or upgrades the status line and hooks and merges `settings.json` per hook entry, so your own hooks survive. It backs up only when something changes and writes atomically. Options: `--dry-run`, `--uninstall [--purge]`, `--claude-dir`, `--no-hooks`, `--refresh-interval`, `--force`, `--bin-dir`, `-y` ([ADR 0009](docs/adr/0009-settings-merge.md)).
- `claude-lens <command>` dispatcher with `version` and `help`. It is installed to `~/.claude/claude-lens/bin/`, and `--bin-dir` adds a symlink. PATH and shell rc files are never touched.
- `render_<module>_full` / `render_<module>_compact` functions in `statusline.conf` override built-in modules, and `lens_builtin` reuses a built-in's text. Names starting with `_` or `lens_` are reserved.
- `CLAUDE_LENS_VERSION`, and test hooks `CLAUDE_LENS_CONF`, `CLAUDE_LENS_WIDTH`, `CLAUDE_LENS_NOW`, `CLAUDE_LENS_CACHE`. `statusline-command.sh` can be sourced as a library without side effects.
- Test suite (`tests/run.sh`): golden-output tests with colour on and off, plus unit and installer tests. CI runs shellcheck, a bash-3.2/BSD lint and the suite on macOS `/bin/bash` 3.2 and Linux bash 5 ([ADR 0006](docs/adr/0006-zero-dependency-test-harness.md)).
- ADRs in `docs/adr/`.

### Changed
- Rendering is about 2 to 5 times faster: awk is gone and far fewer subshells run. `$USER`/`$HOSTNAME` are used before `whoami`/`hostname`.
- `SECOND_LINE_BREAK` now counts the modules that rendered, not positions in `MODULES`, so a hidden module no longer leaves line 1 nearly empty ([ADR 0010](docs/adr/0010-two-line-split-by-rendered-modules.md)).
- A non-numeric `SECOND_LINE_BREAK`, `MAX_WIDTH` or `BAR_*` value falls back to its default instead of printing an error.
- Setup docs (README, SKILL.md) use the installer.

### Fixed
- macOS bash 3.2: the workspace showed `\~/project` instead of `~/project`.
- macOS bash 3.2: the colour-spec regex is now portable.
- Numbers no longer depend on the locale (e.g. `de_DE.UTF-8` printing `1,68` or failing).
- Exponent numbers from jq (e.g. `2E+3` ms) render correctly.
- Width and truncation are UTF-8 safe and never cut a character in half. Under `LC_ALL=C` the line no longer compacts too early.
- `git status` no longer takes the optional index lock.

## [1.0.0] - 2026-11-28

### Added
- Payload modules: identity, workspace, cwd, model, tokens, context bar, cost, rate limit, session, duration, API time, lines, version, fast mode, output style, badges.
- Hook-fed modules via `lens-hook.sh`: tasks, last tool, last turn, waiting, compaction, permission.
- Themes (`default`, `mono`, `solarized`, `nerd-font`), `COLOR_<ROLE>` overrides, bar settings, `NO_COLOR`, `NO_EMOJI`, `ICONS=nerd`.

[Unreleased]: https://github.com/hendrik77/claude-lens/compare/v1.4.0...HEAD
[1.4.0]: https://github.com/hendrik77/claude-lens/compare/v1.3.0...v1.4.0
[1.3.0]: https://github.com/hendrik77/claude-lens/compare/v1.2.0...v1.3.0
[1.2.0]: https://github.com/hendrik77/claude-lens/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/hendrik77/claude-lens/compare/v1.0...v1.1.0
[1.0.0]: https://github.com/hendrik77/claude-lens/releases/tag/v1.0
