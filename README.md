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
| `rate_limit` | `▓▓▓░░░ 51.00% week` | `▓▓▓░░░ 51.00%w` |
| `badges` | `high-effort · thinking` | `🔥🤔` |
| `tasks` | `3 tasks` | `3` (hook) |
| `last_tool` | `Bash(npm test)` | `Bash` (hook) |
| `waiting` | `⏸ needs permission 12s` | `⏸ perm` (hook) |
| `compaction` | `2 compactions` | `⟲2` (hook) |
| `last_turn` | `last turn 4m ago` | `4m ago` (hook) |
| `permission` | `plan mode` | `plan` (hook) |
| `account` | `🏢` (your alias icon) or `me@acme.com · Acme` | `🏢` or `me` |

Modules marked (hook) need the optional hook from step 5.

See [modules.md](modules.md) for the full reference including compact mode options and JSON field names.

## Requirements

- [Claude Code](https://claude.ai/code) CLI
- `jq` (`apt install jq` / `brew install jq`)
- `bash 3+`

## Setup

### 1. Place the skill

If you use [agentskills](https://agentskills.io), clone directly into your skills directory:

```bash
git clone https://github.com/hendrik77/claude-lens ~/.claude/skills/claude-lens
```

### 2. Install the script

```bash
cp ~/.claude/skills/claude-lens/statusline-command.sh ~/.claude/statusline-command.sh
chmod +x ~/.claude/statusline-command.sh
```

### 3. Create your config

```bash
cp ~/.claude/skills/claude-lens/statusline.conf.example ~/.claude/statusline.conf
```

Edit `~/.claude/statusline.conf` to enable or reorder modules.

### 4. Wire into Claude Code

Add to `~/.claude/settings.json`:

```json
{
  "statusLine": {
    "type": "command",
    "command": "bash ~/.claude/statusline-command.sh"
  }
}
```

### 5. Optional: hook-fed modules

`last_tool`, `waiting`, `compaction`, `last_turn`, `permission` and `tasks` need data the status line doesn't receive. A small hook records it per session in `~/.claude/lens/`.

```bash
cp ~/.claude/skills/claude-lens/lens-hook.sh ~/.claude/lens-hook.sh
chmod +x ~/.claude/lens-hook.sh
```

Then merge the `hooks` block from [hooks.json](hooks.json) into `~/.claude/settings.json` (SKILL.md has a jq one-liner that keeps your existing hooks) and restart Claude Code. Adding `"refreshInterval": 5` to the `statusLine` block keeps `last_turn` ticking while idle.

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

## Adding a new module

Add a `render_<name>_full()` and `render_<name>_compact()` function to `statusline-command.sh`, then add `<name>` to `MODULES` in your conf. The assembly loop picks it up automatically.
