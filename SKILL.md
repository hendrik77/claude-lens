---
name: claude-lens
description: Use when setting up or recreating the Claude Code status line with modular PS1-style display (user@host, cwd, git, tokens, model, cost, last tool, compactions, and more) on a new machine or remote VM
---

# Status Line: Modular PS1

## Overview

Configures Claude Code's `statusLine` to display a modular, width-aware status bar. Modules auto-compact on narrow terminals; a second-line fallback handles very narrow widths. Active modules and layout are configured in `~/.claude/statusline.conf`.

Most modules read the JSON Claude Code pipes to the status line. A few (`last_tool`, `waiting`, `compaction`, `last_turn`, `permission`, `tasks`) need data the status line never receives, so an optional hook script records it per session.

All files live next to this SKILL.md. Copy them; never retype them, so the installed copy always matches the repo. Below, `$SKILL_DIR` is the directory containing this file (usually `~/.claude/skills/claude-lens`).

## Requirements

- `jq` on PATH (`apt install jq` / `brew install jq`)
- `bash 3+`

## Setup

Run the installer from `$SKILL_DIR`. It never touches a `settings.json` it cannot parse, keeps the user's own hooks, backs up what it changes, and is safe to re-run.

```bash
"$SKILL_DIR/install.sh" --dry-run   # plan + diff of settings.json, changes nothing
"$SKILL_DIR/install.sh"
```

It installs `statusline-command.sh` and `lens-hook.sh` to `~/.claude/`, creates `~/.claude/statusline.conf` only if missing, wires `statusLine` (with `refreshInterval` 5, which keeps time-based modules such as `last_turn` fresh while idle) and the hooks from `hooks.json`, and puts the `claude-lens` CLI in `~/.claude/claude-lens/` (no PATH or rc changes; `--bin-dir DIR` adds a symlink). A different existing `statusLine` is left alone unless `--force`.

Useful flags: `--no-hooks`, `--refresh-interval N`, `--claude-dir DIR`, `--force`, `-y`, and `--uninstall [--purge]`. Needs `jq` 1.6+. Restart Claude Code afterwards: hooks load at session start.

### Manual fallback

Only if the installer cannot be used:

```bash
cp "$SKILL_DIR/statusline-command.sh" ~/.claude/statusline-command.sh
chmod +x ~/.claude/statusline-command.sh
[ -e ~/.claude/statusline.conf ] || cp "$SKILL_DIR/statusline.conf.example" ~/.claude/statusline.conf
```

Add to `~/.claude/settings.json`, preserving existing keys:

```json
{
  "statusLine": {
    "type": "command",
    "command": "bash ~/.claude/statusline-command.sh",
    "refreshInterval": 5
  }
}
```

For the hook-fed modules (`last_tool`, `waiting`, `compaction`, `last_turn`, `permission`, `tasks`) copy `lens-hook.sh` to `~/.claude/`, `chmod +x` it, and merge the `hooks` block of `$SKILL_DIR/hooks.json` into `settings.json` by hand, leaving the user's own hooks in place.

If the user previously had the old standalone `TodoWrite` hook writing `~/.claude/tasks.json`, it can be removed: `lens-hook.sh` now tracks tasks too.

## Customisation

See `modules.md` in this directory for the full module reference, JSON field names, full/compact output examples, themes and color settings (`THEME=`, `COLOR_<MODULE>=`, bar characters and thresholds, `NO_EMOJI`), and what the hook records.

## Common Mistakes

- **`command not found: jq`** — install jq
- **Status line not showing** — verify `settings.json` uses `bash ~/.claude/...` (bare `~/.claude/...` may not expand `~`)
- **Script not executable** — run `chmod +x ~/.claude/statusline-command.sh`
- **Module missing** — field may not exist in this Claude Code version; modules hide silently when their data is absent
- **Hook modules empty** — hooks load at session start; restart Claude Code after running the installer, and check `~/.claude/lens/` gets a `<session_id>.json`
