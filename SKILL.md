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

### 1. Install the script

```bash
cp "$SKILL_DIR/statusline-command.sh" ~/.claude/statusline-command.sh
chmod +x ~/.claude/statusline-command.sh
```

### 2. Create the conf

Only if `~/.claude/statusline.conf` does not exist yet (don't overwrite the user's choices):

```bash
cp -n "$SKILL_DIR/statusline.conf.example" ~/.claude/statusline.conf
```

### 3. Wire it in settings.json

Add to `~/.claude/settings.json`, preserving any existing keys:

```json
{
  "statusLine": {
    "type": "command",
    "command": "bash ~/.claude/statusline-command.sh",
    "refreshInterval": 5
  }
}
```

`refreshInterval` (seconds) is optional. It keeps time-based modules such as `last_turn` fresh while the session is idle.

### 4. Optional: hook-fed modules

Needed only for `last_tool`, `waiting`, `compaction`, `last_turn`, `permission` and `tasks`.

```bash
cp "$SKILL_DIR/lens-hook.sh" ~/.claude/lens-hook.sh
chmod +x ~/.claude/lens-hook.sh
```

Then merge the `hooks` block from `$SKILL_DIR/hooks.json` into `~/.claude/settings.json`. This keeps the user's own hooks and replaces any earlier claude-lens entries, so it is safe to re-run:

```bash
f=~/.claude/settings.json; [ -f "$f" ] || echo '{}' > "$f"
jq -s '.[0] as $s | .[1].hooks as $h | $s
  | .hooks = ((.hooks // {}) as $o | reduce ($h|keys[]) as $k ($o;
      .[$k] = (((.[$k] // []) | map(select((tostring|contains("lens-hook.sh"))|not))) + $h[$k])))' \
  "$f" "$SKILL_DIR/hooks.json" > "$f.tmp" && mv "$f.tmp" "$f"
```

If the user previously had the old standalone `TodoWrite` hook writing `~/.claude/tasks.json`, it can be removed: `lens-hook.sh` now tracks tasks too.

## Customisation

See `modules.md` in this directory for the full module reference, JSON field names, full/compact output examples, themes and color settings (`THEME=`, `COLOR_<MODULE>=`, bar characters and thresholds, `NO_EMOJI`), and what the hook records.

## Common Mistakes

- **`command not found: jq`** — install jq
- **Status line not showing** — verify `settings.json` uses `bash ~/.claude/...` (bare `~/.claude/...` may not expand `~`)
- **Script not executable** — run `chmod +x ~/.claude/statusline-command.sh`
- **Module missing** — field may not exist in this Claude Code version; modules hide silently when their data is absent
- **Hook modules empty** — hooks load at session start; restart Claude Code after merging `hooks.json`, and check `~/.claude/lens/` gets a `<session_id>.json`
