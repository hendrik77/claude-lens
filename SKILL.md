---
name: claude-lens
description: Use when setting up or recreating the Claude Code status line with modular PS1-style display (user@host, cwd, git, tokens, model, cost, and more) on a new machine or remote VM
---

# Status Line: Modular PS1

## Overview

Configures Claude Code's `statusLine` to display a modular, width-aware status bar. Modules auto-compact on narrow terminals; a second-line fallback handles very narrow widths. Active modules and layout are configured in `~/.claude/statusline.conf`.

## Requirements

- `jq` on PATH (`apt install jq` / `brew install jq`)
- `bash 3+`

## Setup

### 1. Write the script

Create `~/.claude/statusline-command.sh` and `chmod +x` it.  
Full content: see the script block below.

### 2. Write the default conf

Create `~/.claude/statusline.conf`:

```bash
# Claude Code status line configuration
# Ordered list of active modules (space-separated, use _ not -)
# cwd is an alternative to workspace — shows current dir instead of project root
MODULES="user_host workspace git model tokens cost session_id rate_limit badges tasks"

# Layout
MAX_WIDTH=120          # fallback if $COLUMNS unavailable
SEPARATOR=" | "        # rendered between modules
SECOND_LINE_BREAK=3    # wrap after module N onto line 2 (0 = disabled, grow instead)

# Per-module compact overrides
USER_HOST_COMPACT=short_host   # short_host | user_only | initials
CWD_COMPACT=basename           # basename | tilde | short (~/D/p)
MODEL_COMPACT=family_version   # family_version (sonnet 4.6) | family (sonnet) | full (claude-sonnet-4-6)
CONTEXT_BAR_COMPACT=percent    # percent (45%) | bar (▓▓░░ no label)
TOKENS_COMPACT=numbers         # numbers (12k/200k) | percent (45%)
RATE_LIMIT_WINDOW=seven_day    # seven_day | five_hour

# Appearance
THEME=default                  # default | mono | solarized | nerd-font (needs a Nerd Font)
# ICONS=nerd                   # none | nerd — module icons (nerd-font theme turns this on)
# NO_EMOJI=1                   # text badges (H+T) instead of 🔥🤔 — keeps width math exact

# Context and rate-limit bars
# BAR_FILLED="▓"               # e.g. "█", "#", "■"
# BAR_EMPTY="░"                # e.g. "-", "·", "□"
# BAR_WARN=50                  # % at which bars turn to the WARN color
# BAR_CRIT=80                  # % at which bars turn to the CRIT color

# Per-module color overrides (win over the theme). A spec is space-separated
# words: color names (red, bright_blue, on_black), attributes (bold, dim,
# italic, underline, reverse), hex (#268bd2), raw SGR (01;32, 38;5;136),
# or "none". Set to "" to turn a module's color off.
# COLOR_USER_HOST="bold green"
# COLOR_WORKSPACE="bold blue"
# COLOR_CWD="bold blue"
# COLOR_GIT="magenta"
# COLOR_MODEL="cyan"
# COLOR_TOKENS="yellow"
# COLOR_COST="#d33682"
# COLOR_SESSION_ID="dim"
# COLOR_TASKS="bright_yellow"
# COLOR_BADGES="none"
# COLOR_SEPARATOR="dim"
# COLOR_OK="green"             # bar below BAR_WARN
# COLOR_WARN="yellow"          # bar between BAR_WARN and BAR_CRIT
# COLOR_CRIT="bold red"        # bar at or above BAR_CRIT
# NO_COLOR=1 in the environment disables all color (https://no-color.org)

# cost module uses .cost.total_cost_usd from Claude Code payload (no manual pricing needed)
```

### 3. Wire it in settings.json

Add to `~/.claude/settings.json`:

```json
{
  "statusLine": {
    "type": "command",
    "command": "bash ~/.claude/statusline-command.sh"
  }
}
```

Preserve any existing keys — only add/update the `statusLine` block.

## Customisation

See `modules.md` in this directory for the full module reference, JSON field names, full/compact output examples, themes and color settings, and the optional `tasks` hook setup.

## Common Mistakes

- **`command not found: jq`** — install jq
- **Status line not showing** — verify `settings.json` uses `bash ~/.claude/...` (bare `~/.claude/...` may not expand `~`)
- **Script not executable** — run `chmod +x ~/.claude/statusline-command.sh`
- **Module missing** — field may not exist in this Claude Code version; modules hide silently when their JSON field is absent

---

## Script: ~/.claude/statusline-command.sh

```bash
#!/usr/bin/env bash
# shellcheck disable=SC1090,SC2034  # conf is dynamic; T_* theme vars are read indirectly
source ~/.claude/statusline.conf 2>/dev/null

MODULES="${MODULES:-user_host workspace tokens}"
SEPARATOR="${SEPARATOR:- | }"
MAX_WIDTH="${MAX_WIDTH:-120}"
SECOND_LINE_BREAK="${SECOND_LINE_BREAK:-0}"

INPUT=$(cat)
CWD=$(echo "$INPUT"         | jq -r '.cwd // empty')
TOKENS_USED=$(echo "$INPUT" | jq -r '.context_window.total_input_tokens // empty')
TOKENS_MAX=$(echo "$INPUT"  | jq -r '.context_window.context_window_size // empty')
MODEL=$(echo "$INPUT"       | jq -r '.model.id // empty')
COST_USD=$(echo "$INPUT"       | jq -r '.cost.total_cost_usd // empty')
SESSION=$(echo "$INPUT"        | jq -r '.session_id // empty')
RATE_7D=$(echo "$INPUT"        | jq -r '.rate_limits.seven_day.used_percentage // empty')
RATE_5H=$(echo "$INPUT"        | jq -r '.rate_limits.five_hour.used_percentage // empty')
EFFORT=$(echo "$INPUT"         | jq -r '.effort.level // empty')
THINKING=$(echo "$INPUT"       | jq -r '.thinking.enabled // empty')
WORKSPACE_DIR=$(echo "$INPUT"  | jq -r '.workspace.project_dir // empty')

# ── theme & colors ─────────────────────────────────────────────────────────
# Color specs are space-separated words: a color name (red, bright_blue,
# on_black), an attribute (bold, dim, italic, underline, reverse), a hex
# color (#268bd2), a raw SGR code (01;32 or 38;5;136), or "none".
# Roles: one per colored module, plus SEPARATOR and the OK/WARN/CRIT levels
# used by context_bar and rate_limit.
COLOR_ROLES="USER_HOST WORKSPACE CWD GIT MODEL TOKENS COST SESSION_ID TASKS BADGES SEPARATOR OK WARN CRIT"

_theme_default() {
  T_USER_HOST="01;32"; T_WORKSPACE="01;34"; T_CWD="01;34"; T_TOKENS="00;33"
  T_GIT=""; T_MODEL=""; T_COST=""; T_SESSION_ID=""; T_TASKS=""; T_BADGES=""
  T_SEPARATOR=""; T_OK="0;32"; T_WARN="0;33"; T_CRIT="0;31"
}
_theme_mono() {
  # No colors; bars use attributes so the warning levels stay visible.
  T_USER_HOST="bold"; T_WORKSPACE="bold"; T_CWD="bold"; T_TOKENS=""
  T_GIT=""; T_MODEL=""; T_COST=""; T_SESSION_ID="dim"; T_TASKS=""; T_BADGES=""
  T_SEPARATOR="dim"; T_OK=""; T_WARN="bold"; T_CRIT="bold reverse"
}
_theme_solarized() {
  # Solarized accents (256-color approximations, readable on dark and light)
  T_USER_HOST="38;5;64"; T_WORKSPACE="1;38;5;33"; T_CWD="1;38;5;33"
  T_GIT="38;5;61"; T_MODEL="38;5;37"; T_TOKENS="38;5;136"; T_COST="38;5;125"
  T_SESSION_ID="38;5;244"; T_TASKS="38;5;166"; T_BADGES="38;5;166"
  T_SEPARATOR="38;5;240"; T_OK="38;5;64"; T_WARN="38;5;136"; T_CRIT="38;5;160"
}
_theme_nerd_font() {
  # Default colors plus Nerd Font icons and solid bars (needs a Nerd Font)
  _theme_default
  T_GIT="0;35"; T_MODEL="0;36"
  T_ICONS=nerd; T_BAR_FILLED="█"; T_BAR_EMPTY="░"
}

T_ICONS=none; T_BAR_FILLED="▓"; T_BAR_EMPTY="░"
case "${THEME:-default}" in
  mono)                  _theme_mono ;;
  solarized)             _theme_solarized ;;
  nerd-font|nerd_font)   _theme_nerd_font ;;
  *)                     _theme_default ;;
esac

ESC=$(printf '\033')
C_RESET="${ESC}[00m"

# Turn a color spec into an escape sequence; result in REPLY ("" for none).
_sgr() {
  local word codes="" c
  REPLY=""
  for word in ${1//,/ }; do
    c=""
    case "$word" in
      none|plain|default) ;;
      bold) c=1 ;; dim) c=2 ;; italic) c=3 ;; underline) c=4 ;; reverse) c=7 ;;
      black) c=30 ;; red) c=31 ;; green) c=32 ;; yellow) c=33 ;;
      blue) c=34 ;; magenta) c=35 ;; cyan) c=36 ;; white) c=37 ;;
      bright_black|gray|grey) c=90 ;; bright_red) c=91 ;; bright_green) c=92 ;;
      bright_yellow) c=93 ;; bright_blue) c=94 ;; bright_magenta) c=95 ;;
      bright_cyan) c=96 ;; bright_white) c=97 ;;
      on_black) c=40 ;; on_red) c=41 ;; on_green) c=42 ;; on_yellow) c=43 ;;
      on_blue) c=44 ;; on_magenta) c=45 ;; on_cyan) c=46 ;; on_white) c=47 ;;
      \#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F])
        c="38;2;$((16#${word:1:2}));$((16#${word:3:2}));$((16#${word:5:2}))" ;;
      *) [[ "$word" =~ ^[0-9]+(;[0-9]+)*$ ]] && c="$word" ;;
    esac
    [[ -n "$c" ]] && codes+="${codes:+;}$c"
  done
  [[ -n "$codes" ]] && REPLY="${ESC}[${codes}m"
}

# CLR_<ROLE> = COLOR_<ROLE> from the conf if set (even to ""), else theme default.
# NO_COLOR (https://no-color.org) disables all color.
for _role in $COLOR_ROLES; do
  _ovr="COLOR_${_role}"; _thm="T_${_role}"
  if [[ -n "${NO_COLOR:-}" ]]; then REPLY=""
  elif declare -p "$_ovr" >/dev/null 2>&1; then _sgr "${!_ovr}"
  else _sgr "${!_thm}"
  fi
  printf -v "CLR_${_role}" '%s' "$REPLY"
done
unset _role _ovr _thm

ICONS="${ICONS:-$T_ICONS}"
BAR_FILLED="${BAR_FILLED:-$T_BAR_FILLED}"
BAR_EMPTY="${BAR_EMPTY:-$T_BAR_EMPTY}"
BAR_WARN="${BAR_WARN:-50}"
BAR_CRIT="${BAR_CRIT:-80}"
[[ "$BAR_WARN" =~ ^[0-9]+$ ]] || BAR_WARN=50
[[ "$BAR_CRIT" =~ ^[0-9]+$ ]] || BAR_CRIT=80
case "${NO_EMOJI:-0}" in 1|true|yes|on) NO_EMOJI=1 ;; *) NO_EMOJI=0 ;; esac

# paint ROLE TEXT — print TEXT in the role's color (plain if the role has none)
paint() {
  local v="CLR_$1"
  if [[ -n "${!v}" ]]; then printf '%s%s%s' "${!v}" "$2" "$C_RESET"
  else printf '%s' "$2"
  fi
}

# icon NAME — Nerd Font glyph plus a space when ICONS=nerd, else nothing
icon() {
  [[ "$ICONS" == "nerd" ]] || return 0
  local g
  case "$1" in
    user)    g=$'\xef\x80\x87' ;;  # nf-fa-user
    folder)  g=$'\xef\x81\xbb' ;;  # nf-fa-folder
    git)     g=$'\xee\x82\xa0' ;;  # powerline branch
    model)   g=$'\xef\x8b\x9b' ;;  # nf-fa-microchip
    tokens)  g=$'\xef\x87\x80' ;;  # nf-fa-database
    tasks)   g=$'\xef\x82\xae' ;;  # nf-fa-tasks
    *) return 0 ;;
  esac
  printf '%s ' "$g"
}

strip_ansi() { printf '%s' "$1" | sed "s/${ESC}\[[0-9;]*m//g"; }

# ── user_host ──────────────────────────────────────────────────────────────
render_user_host_full() {
  paint USER_HOST "$(icon user)$(whoami)@$(hostname -s)"
}
render_user_host_compact() {
  local text
  case "${USER_HOST_COMPACT:-short_host}" in
    user_only) text="$(whoami)" ;;
    initials)  text="$(whoami | cut -c1)@$(hostname -s | cut -c1-3)" ;;
    *)         text="$(whoami | cut -c1)@$(hostname -s | cut -c1-4)" ;;
  esac
  paint USER_HOST "$(icon user)${text}"
}

# ── cwd ────────────────────────────────────────────────────────────────────
render_cwd_full() {
  [[ -z "$CWD" ]] && return
  paint CWD "$(icon folder)${CWD}"
}
render_cwd_compact() {
  [[ -z "$CWD" ]] && return
  local text
  case "${CWD_COMPACT:-basename}" in
    tilde) text="${CWD/#$HOME/\~}" ;;
    short)
      local rel="${CWD/#$HOME/\~}"
      local base; base=$(basename "$rel")
      local dir;  dir=$(dirname "$rel")
      local short_dir
      short_dir=$(printf '%s' "$dir" | awk -F'/' '{
        printf "%s", $1
        for (i=2; i<=NF; i++) printf "/%s", substr($i,1,1)
        print ""
      }')
      text="${short_dir}/${base}"
      ;;
    *) text="$(basename "$CWD")" ;;
  esac
  paint CWD "$(icon folder)${text}"
}

# ── git ────────────────────────────────────────────────────────────────────
render_git_full() {
  [[ -z "$CWD" ]] && return
  local branch
  branch=$(git -C "$CWD" rev-parse --abbrev-ref HEAD 2>/dev/null) || return
  local dirty
  dirty=$(git -C "$CWD" status --porcelain 2>/dev/null | head -1)
  [[ -n "$dirty" ]] && branch+="*"
  paint GIT "$(icon git)${branch}"
}
render_git_compact() { render_git_full; }

# ── model ──────────────────────────────────────────────────────────────────
render_model_full() {
  [[ -z "$MODEL" ]] && return
  paint MODEL "$(icon model)${MODEL}"
}
render_model_compact() {
  [[ -z "$MODEL" ]] && return
  local text family version
  case "${MODEL_COMPACT:-family_version}" in
    full) text="$MODEL" ;;
    family_version)
      family=$(printf '%s' "$MODEL" | sed 's/claude-\([a-z]*\)-.*/\1/')
      if [[ -z "$family" || "$family" == "$MODEL" ]]; then
        text="$MODEL"
      else
        version=$(printf '%s' "$MODEL" | sed "s/claude-${family}-//" | tr '-' '.')
        text="${family} ${version}"
      fi
      ;;
    *)
      text=$(printf '%s' "$MODEL" | sed 's/claude-\([a-z]*\)-.*/\1/')
      ;;
  esac
  paint MODEL "$(icon model)${text}"
}

# ── tokens ─────────────────────────────────────────────────────────────────
render_tokens_full() {
  [[ -z "$TOKENS_USED" || -z "$TOKENS_MAX" ]] && return
  local used_k total_k
  used_k=$(awk "BEGIN {printf \"%.0f\", $TOKENS_USED / 1000}")
  total_k=$(awk "BEGIN {printf \"%.0f\", $TOKENS_MAX / 1000}")
  paint TOKENS "$(icon tokens)${used_k}k/${total_k}k tokens"
}
render_tokens_compact() {
  [[ -z "$TOKENS_USED" || -z "$TOKENS_MAX" ]] && return
  case "${TOKENS_COMPACT:-numbers}" in
    percent)
      local pct
      pct=$(awk "BEGIN {printf \"%.0f\", ($TOKENS_USED / $TOKENS_MAX) * 100}")
      paint TOKENS "$(icon tokens)${pct}%"
      ;;
    *)
      local used_k total_k
      used_k=$(awk "BEGIN {printf \"%.0f\", $TOKENS_USED / 1000}")
      total_k=$(awk "BEGIN {printf \"%.0f\", $TOKENS_MAX / 1000}")
      paint TOKENS "$(icon tokens)${used_k}k/${total_k}k"
      ;;
  esac
}

# ── context_bar ────────────────────────────────────────────────────────────
# _bar_level PCT — the color role for a usage percentage (BAR_WARN / BAR_CRIT)
_bar_level() {
  local pct=$1
  if   (( pct < BAR_WARN )); then printf 'OK'
  elif (( pct < BAR_CRIT )); then printf 'WARN'
  else                            printf 'CRIT'
  fi
}
_bar_chars() {
  local pct=$1 width=$2
  local filled empty i bar=""
  filled=$(awk "BEGIN {n=int(($pct/100.0)*$width+0.5); print (n>$width)?$width:n}")
  empty=$(( width - filled ))
  for ((i=0; i<filled; i++)); do bar+="$BAR_FILLED"; done
  for ((i=0; i<empty;  i++)); do bar+="$BAR_EMPTY"; done
  printf '%s' "$bar"
}
render_context_bar_full() {
  [[ -z "$TOKENS_USED" || -z "$TOKENS_MAX" ]] && return
  local pct
  pct=$(awk "BEGIN {printf \"%.0f\", ($TOKENS_USED / $TOKENS_MAX) * 100}")
  paint "$(_bar_level "$pct")" "$(_bar_chars "$pct" 8) ${pct}%"
}
render_context_bar_compact() {
  [[ -z "$TOKENS_USED" || -z "$TOKENS_MAX" ]] && return
  local pct level
  pct=$(awk "BEGIN {printf \"%.0f\", ($TOKENS_USED / $TOKENS_MAX) * 100}")
  level=$(_bar_level "$pct")
  case "${CONTEXT_BAR_COMPACT:-percent}" in
    bar) paint "$level" "$(_bar_chars "$pct" 4)" ;;
    *)   paint "$level" "${pct}%" ;;
  esac
}

# ── cost ───────────────────────────────────────────────────────────────────
# Uses pre-calculated .cost.total_cost_usd from Claude Code payload
render_cost_full()    { [[ -z "$COST_USD" ]] && return; paint COST "$(printf '~$%.2f' "$COST_USD")"; }
render_cost_compact() { [[ -z "$COST_USD" ]] && return; paint COST "$(printf '$%.2f' "$COST_USD")"; }

# ── response_time ──────────────────────────────────────────────────────────
# .response_time_ms is absent from Claude Code payload — module always hides
render_response_time_full()    { return; }
render_response_time_compact() { return; }

# ── session_id ─────────────────────────────────────────────────────────────
render_session_id_full()    { [[ -z "$SESSION" ]] && return; paint SESSION_ID "#${SESSION:0:6}"; }
render_session_id_compact() { [[ -z "$SESSION" ]] && return; paint SESSION_ID "#${SESSION:0:4}"; }

# ── permission ─────────────────────────────────────────────────────────────
# .permission_mode is absent from Claude Code payload — module always hides
render_permission_full()    { return; }
render_permission_compact() { return; }

# ── compaction ─────────────────────────────────────────────────────────────
# .compacted is absent from Claude Code payload — module always hides
render_compaction_full()    { return; }
render_compaction_compact() { return; }

# ── tasks ──────────────────────────────────────────────────────────────────
_task_count() {
  local f="$HOME/.claude/tasks.json"
  [[ ! -f "$f" ]] && return
  local count; count=$(jq -r '.count // empty' "$f" 2>/dev/null)
  [[ "$count" =~ ^[0-9]+$ && "$count" != "0" ]] || return
  printf '%s' "$count"
}
render_tasks_full() {
  local count; count=$(_task_count)
  [[ -z "$count" ]] && return
  paint TASKS "$(icon tasks)${count} tasks"
}
render_tasks_compact() {
  local count; count=$(_task_count)
  [[ -z "$count" ]] && return
  paint TASKS "$(icon tasks)${count}"
}

# ── rate_limit ─────────────────────────────────────────────────────────────
_rate_pct() {
  case "${RATE_LIMIT_WINDOW:-seven_day}" in
    five_hour) printf '%s' "$RATE_5H" ;;
    *)         printf '%s' "$RATE_7D" ;;
  esac
}
_rate_label() {
  case "${RATE_LIMIT_WINDOW:-seven_day}" in
    five_hour) printf '5h' ;;
    *)         printf 'week' ;;
  esac
}
render_rate_limit_full() {
  local pct; pct=$(_rate_pct)
  [[ -z "$pct" ]] && return
  local pct_int; pct_int=$(awk "BEGIN {printf \"%.0f\", $pct}")
  local pct_fmt; pct_fmt=$(awk "BEGIN {printf \"%.2f\", $pct}")
  paint "$(_bar_level "$pct_int")" "$(_bar_chars "$pct_int" 6) ${pct_fmt}% $(_rate_label)"
}
render_rate_limit_compact() {
  local pct; pct=$(_rate_pct)
  [[ -z "$pct" ]] && return
  local pct_int; pct_int=$(awk "BEGIN {printf \"%.0f\", $pct}")
  local pct_fmt; pct_fmt=$(awk "BEGIN {printf \"%.2f\", $pct}")
  paint "$(_bar_level "$pct_int")" "$(_bar_chars "$pct_int" 6) ${pct_fmt}%w"
}

# ── badges ─────────────────────────────────────────────────────────────────
render_badges_full() {
  local parts=() result="" sep="" p
  case "$EFFORT" in
    high)   parts+=("high-effort") ;;
    medium) parts+=("med-effort") ;;
  esac
  [[ "$THINKING" == "true" ]] && parts+=("thinking")
  [[ ${#parts[@]} -eq 0 ]] && return
  for p in "${parts[@]}"; do result+="${sep}${p}"; sep=" · "; done
  paint BADGES "$result"
}
render_badges_compact() {
  # Glyph sets: emoji (default), nerd (ICONS=nerd), text (NO_EMOJI=1)
  local hi med think out=""
  if   [[ "$ICONS" == "nerd" ]]; then hi=$'\xef\x81\xad'; med="◈"; think=$'\xef\x83\xab'  # nf-fa-fire, nf-fa-lightbulb_o
  elif [[ "$NO_EMOJI" == "1" ]]; then hi="H"; med="M"; think="T"
  else                                hi="🔥"; med="◈"; think="🤔"
  fi
  case "$EFFORT" in
    high)   out+="$hi" ;;
    medium) out+="$med" ;;
  esac
  if [[ "$THINKING" == "true" ]]; then
    [[ -n "$out" && "$NO_EMOJI" == "1" && "$ICONS" != "nerd" ]] && out+="+"
    out+="$think"
  fi
  [[ -z "$out" ]] && return
  paint BADGES "$out"
}

# ── workspace ──────────────────────────────────────────────────────────────
render_workspace_full() {
  [[ -z "$WORKSPACE_DIR" ]] && return
  paint WORKSPACE "$(icon folder)${WORKSPACE_DIR/#$HOME/\~}"
}
render_workspace_compact() {
  [[ -z "$WORKSPACE_DIR" ]] && return
  paint WORKSPACE "$(icon folder)$(basename "$WORKSPACE_DIR")"
}

# ── assembly ───────────────────────────────────────────────────────────────
assemble() {
  local mode=$1
  local parts=() mod val result="" sep="" sep_painted
  sep_painted=$(paint SEPARATOR "$SEPARATOR")
  for mod in ${MODULES}; do
    [[ "$mod" =~ ^[a-z_]+$ ]] || continue
    val=$(render_${mod}_${mode} 2>/dev/null)
    [[ -n "$val" ]] && parts+=("$val")
  done
  for val in "${parts[@]}"; do
    result+="${sep}${val}"
    sep="$sep_painted"
  done
  printf '%s' "$result"
}

# ── render ─────────────────────────────────────────────────────────────────
WIDTH=$( { tput cols </dev/tty; } 2>/dev/null || printf '%s' "${COLUMNS:-${MAX_WIDTH}}")
LINE=$(assemble full)
LINE_PLAIN=$(strip_ansi "$LINE")

if (( ${#LINE_PLAIN} > WIDTH )); then
  LINE=$(assemble compact)
  LINE_PLAIN=$(strip_ansi "$LINE")
fi

if [[ "${SECOND_LINE_BREAK}" -gt 0 ]] && (( ${#LINE_PLAIN} > WIDTH )); then
  read -ra all_mods <<< "$MODULES"
  L1="${all_mods[*]:0:$SECOND_LINE_BREAK}"
  L2="${all_mods[*]:$SECOND_LINE_BREAK}"
  LINE1=$(MODULES="$L1" assemble compact)
  LINE2=$(MODULES="$L2" assemble compact)
  printf '%s\n%s' "$LINE1" "$LINE2"
  exit 0
fi

printf '%s' "$LINE"
```
