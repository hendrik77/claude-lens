#!/usr/bin/env bash
# shellcheck disable=SC1090,SC2034  # conf is dynamic; T_* theme vars are read indirectly
source ~/.claude/statusline.conf 2>/dev/null

MODULES="${MODULES:-user_host workspace tokens}"
SEPARATOR="${SEPARATOR:- | }"
MAX_WIDTH="${MAX_WIDTH:-120}"
SECOND_LINE_BREAK="${SECOND_LINE_BREAK:-0}"

INPUT=$(cat)
# Parse every payload field in one jq call; @sh quotes values safely for eval.
eval "$(printf '%s' "$INPUT" | jq -r '
  def v(f): f // "" | tostring;
  @sh "CWD=\(v(.cwd))",
  @sh "TOKENS_USED=\(v(.context_window.total_input_tokens))",
  @sh "TOKENS_MAX=\(v(.context_window.context_window_size))",
  @sh "CONTEXT_PCT=\(v(.context_window.used_percentage))",
  @sh "MODEL=\(v(.model.id))",
  @sh "MODEL_NAME=\(v(.model.display_name))",
  @sh "COST_USD=\(v(.cost.total_cost_usd))",
  @sh "DURATION_MS=\(v(.cost.total_duration_ms))",
  @sh "API_DURATION_MS=\(v(.cost.total_api_duration_ms))",
  @sh "LINES_ADDED=\(v(.cost.total_lines_added))",
  @sh "LINES_REMOVED=\(v(.cost.total_lines_removed))",
  @sh "SESSION=\(v(.session_id))",
  @sh "SESSION_NAME=\(v(.session_name))",
  @sh "VERSION=\(v(.version))",
  @sh "OUTPUT_STYLE=\(v(.output_style.name))",
  @sh "PERMISSION_MODE=\(v(.permission_mode))",
  @sh "FAST_MODE=\(v(.fast_mode))",
  @sh "RATE_7D=\(v(.rate_limits.seven_day.used_percentage))",
  @sh "RATE_5H=\(v(.rate_limits.five_hour.used_percentage))",
  @sh "EFFORT=\(v(.effort.level))",
  @sh "THINKING=\(v(.thinking.enabled))",
  @sh "WORKSPACE_DIR=\(v(.workspace.project_dir))"
' 2>/dev/null)"

# ── hook state ─────────────────────────────────────────────────────────────
# Written by lens-hook.sh (see hooks.json). Feeds last_tool, waiting,
# compaction, last_turn, permission and tasks. Missing file = modules hide.
LENS_DIR="${CLAUDE_LENS_DIR:-$HOME/.claude/lens}"
NOW=$(date +%s)
LAST_TOOL="" LAST_TOOL_DETAIL="" WAITING="" WAITING_SINCE="" COMPACTIONS=""
TURN_STARTED="" TURN_ENDED="" PERM_MODE="" HOOK_TASKS=""
if [[ "$SESSION" =~ ^[A-Za-z0-9_-]+$ && -s "$LENS_DIR/$SESSION.json" ]]; then
  IFS=$'\x1f' read -r LAST_TOOL LAST_TOOL_DETAIL WAITING WAITING_SINCE COMPACTIONS \
    TURN_STARTED TURN_ENDED PERM_MODE HOOK_TASKS < <(
    jq -r '[.last_tool, .last_tool_detail, .waiting, .waiting_since, .compactions,
            .turn_started_at, .turn_ended_at, .permission_mode, .tasks]
           | map(if . == null then "" else tostring end) | join("\u001f")' \
      "$LENS_DIR/$SESSION.json" 2>/dev/null)
fi
PERM_MODE="${PERMISSION_MODE:-$PERM_MODE}"

# ── theme & colors ─────────────────────────────────────────────────────────
# Color specs are space-separated words: a color name (red, bright_blue,
# on_black), an attribute (bold, dim, italic, underline, reverse), a hex
# color (#268bd2), a raw SGR code (01;32 or 38;5;136), or "none".
# Roles: one per colored module, plus SEPARATOR and the OK/WARN/CRIT levels
# used by context_bar and rate_limit.
COLOR_ROLES="USER_HOST WORKSPACE CWD GIT MODEL TOKENS COST SESSION_ID SESSION_NAME TASKS BADGES
  PERMISSION WAITING LAST_TOOL COMPACTION LAST_TURN DURATION API_TIME LINES_ADDED LINES_REMOVED
  VERSION FAST_MODE OUTPUT_STYLE ACCOUNT SEPARATOR OK WARN CRIT"

_theme_default() {
  T_USER_HOST="01;32"; T_WORKSPACE="01;34"; T_CWD="01;34"; T_TOKENS="00;33"
  T_GIT=""; T_MODEL=""; T_COST=""; T_SESSION_ID=""; T_SESSION_NAME=""; T_TASKS=""; T_BADGES=""
  T_PERMISSION="0;33"; T_WAITING="0;31"; T_LAST_TOOL=""; T_COMPACTION=""; T_LAST_TURN=""
  T_DURATION=""; T_API_TIME=""; T_LINES_ADDED="0;32"; T_LINES_REMOVED="0;31"
  T_VERSION=""; T_FAST_MODE=""; T_OUTPUT_STYLE=""; T_ACCOUNT="0;36"
  T_SEPARATOR=""; T_OK="0;32"; T_WARN="0;33"; T_CRIT="0;31"
}
_theme_mono() {
  # No colors; bars use attributes so the warning levels stay visible.
  T_USER_HOST="bold"; T_WORKSPACE="bold"; T_CWD="bold"; T_TOKENS=""
  T_GIT=""; T_MODEL=""; T_COST=""; T_SESSION_ID="dim"; T_SESSION_NAME=""; T_TASKS=""; T_BADGES=""
  T_PERMISSION="bold"; T_WAITING="bold reverse"; T_LAST_TOOL=""; T_COMPACTION=""; T_LAST_TURN="dim"
  T_DURATION="dim"; T_API_TIME="dim"; T_LINES_ADDED=""; T_LINES_REMOVED=""
  T_VERSION="dim"; T_FAST_MODE="bold"; T_OUTPUT_STYLE=""; T_ACCOUNT="bold"
  T_SEPARATOR="dim"; T_OK=""; T_WARN="bold"; T_CRIT="bold reverse"
}
_theme_solarized() {
  # Solarized accents (256-color approximations, readable on dark and light)
  T_USER_HOST="38;5;64"; T_WORKSPACE="1;38;5;33"; T_CWD="1;38;5;33"
  T_GIT="38;5;61"; T_MODEL="38;5;37"; T_TOKENS="38;5;136"; T_COST="38;5;125"
  T_SESSION_ID="38;5;244"; T_SESSION_NAME="38;5;37"; T_TASKS="38;5;166"; T_BADGES="38;5;166"
  T_PERMISSION="38;5;136"; T_WAITING="38;5;160"; T_LAST_TOOL="38;5;61"; T_COMPACTION="38;5;166"
  T_LAST_TURN="38;5;244"; T_DURATION="38;5;244"; T_API_TIME="38;5;244"
  T_LINES_ADDED="38;5;64"; T_LINES_REMOVED="38;5;160"
  T_VERSION="38;5;244"; T_FAST_MODE="38;5;166"; T_OUTPUT_STYLE="38;5;61"; T_ACCOUNT="38;5;37"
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
    account) g=$'\xef\x8a\xbd' ;;  # nf-fa-user_circle_o
    *) return 0 ;;
  esac
  printf '%s ' "$g"
}

# glyph NAME — status symbol for the current mode, with a trailing space where
# it prefixes text: Nerd Font (ICONS=nerd), plain text (NO_EMOJI=1) or emoji.
glyph() {
  local nerd text emoji
  case "$1" in
    pause) nerd=$'\xef\x81\x8c ' text="! "  emoji="⏸ " ;;  # nf-fa-pause
    clock) nerd=$'\xef\x80\x97 ' text=""    emoji="⏱ " ;;  # nf-fa-clock_o
    bolt)  nerd=$'\xef\x83\xa7'  text="F"   emoji="⚡" ;;  # nf-fa-bolt
    *) return 0 ;;
  esac
  if   [[ "$ICONS" == "nerd" ]];  then printf '%s' "$nerd"
  elif [[ "$NO_EMOJI" == "1" ]];  then printf '%s' "$text"
  else                                 printf '%s' "$emoji"
  fi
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
  if [[ "${MODEL_FULL:-id}" == "display_name" && -n "$MODEL_NAME" ]]; then
    paint MODEL "$(icon model)${MODEL_NAME}"; return
  fi
  [[ -z "$MODEL" ]] && return
  paint MODEL "$(icon model)${MODEL}"
}
render_model_compact() {
  [[ -z "$MODEL" ]] && return
  local text family version
  case "${MODEL_COMPACT:-family_version}" in
    full) text="$MODEL" ;;
    display_name) text="${MODEL_NAME:-$MODEL}" ;;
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

# Context usage %: prefer Claude Code's pre-calculated .context_window.used_percentage,
# fall back to total_input_tokens / context_window_size.
_context_pct() {
  if [[ -n "$CONTEXT_PCT" ]]; then
    awk "BEGIN {printf \"%.0f\", $CONTEXT_PCT}"
  elif [[ -n "$TOKENS_USED" && -n "$TOKENS_MAX" && "$TOKENS_MAX" != "0" ]]; then
    awk "BEGIN {printf \"%.0f\", ($TOKENS_USED / $TOKENS_MAX) * 100}"
  fi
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
      local pct; pct=$(_context_pct)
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
  local pct
  pct=$(_context_pct)
  [[ -z "$pct" ]] && return
  paint "$(_bar_level "$pct")" "$(_bar_chars "$pct" 8) ${pct}%"
}
render_context_bar_compact() {
  local pct level
  pct=$(_context_pct)
  [[ -z "$pct" ]] && return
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

# ── session_id ─────────────────────────────────────────────────────────────
render_session_id_full()    { [[ -z "$SESSION" ]] && return; paint SESSION_ID "#${SESSION:0:6}"; }
render_session_id_compact() { [[ -z "$SESSION" ]] && return; paint SESSION_ID "#${SESSION:0:4}"; }

# ── shared: durations ──────────────────────────────────────────────────────
# 42s · 7m · 1h05m · 3d
_fmt_dur() {
  local t=$1
  (( t < 0 )) && t=0
  if   (( t < 60 ));    then printf '%ds' "$t"
  elif (( t < 3600 ));  then printf '%dm' $(( t / 60 ))
  elif (( t < 86400 )); then printf '%dh%02dm' $(( t / 3600 )) $(( t % 3600 / 60 ))
  else                       printf '%dd' $(( t / 86400 ))
  fi
}

# ── permission ─────────────────────────────────────────────────────────────
# .permission_mode from the payload if Claude Code fills it (it is null as of
# 2.1.332), otherwise as last reported to lens-hook.sh. "default" hides.
render_permission_full() {
  case "$PERM_MODE" in
    ""|default)        return ;;
    plan)              paint PERMISSION "plan mode" ;;
    acceptEdits)       paint PERMISSION "accept edits" ;;
    bypassPermissions) paint CRIT "bypass perms" ;;
    auto)              paint PERMISSION "auto mode" ;;
    dontAsk)           paint PERMISSION "don't ask" ;;
    *)                 paint PERMISSION "$PERM_MODE" ;;
  esac
}
render_permission_compact() {
  case "$PERM_MODE" in
    ""|default)        return ;;
    plan)              paint PERMISSION "plan" ;;
    acceptEdits)       paint PERMISSION "edits" ;;
    bypassPermissions) paint CRIT "bypass" ;;
    auto)              paint PERMISSION "auto" ;;
    dontAsk)           paint PERMISSION "noask" ;;
    *)                 paint PERMISSION "$PERM_MODE" ;;
  esac
}

# ── waiting ────────────────────────────────────────────────────────────────
# Shown while Claude Code is waiting for you to answer a permission prompt.
# Claude Code hides the status line while its own prompt is on screen, so this
# mostly shows in a second session's view of the same state, or right after.
render_waiting_full() {
  [[ "$WAITING" == "true" ]] || return
  local age=""
  [[ "$WAITING_SINCE" =~ ^[0-9]+$ ]] && age=" $(_fmt_dur $(( NOW - WAITING_SINCE )))"
  paint WAITING "$(glyph pause)needs permission${age}"
}
render_waiting_compact() {
  [[ "$WAITING" == "true" ]] || return
  paint WAITING "$(glyph pause)perm"
}

# ── last_tool ──────────────────────────────────────────────────────────────
# Most recent tool call, e.g. Bash(npm test) or Read(statusline.conf).
render_last_tool_full() {
  [[ -z "$LAST_TOOL" ]] && return
  local name="$LAST_TOOL" detail="$LAST_TOOL_DETAIL"
  [[ "$name" == mcp__* ]] && name="${name##*__}"
  local max="${LAST_TOOL_MAX:-30}"
  (( ${#detail} > max )) && detail="${detail:0:max-1}…"
  if [[ -n "$detail" ]]; then paint LAST_TOOL "${name}(${detail})"
  else                        paint LAST_TOOL "$name"
  fi
}
render_last_tool_compact() {
  [[ -z "$LAST_TOOL" ]] && return
  local name="$LAST_TOOL"
  [[ "$name" == mcp__* ]] && name="${name##*__}"
  paint LAST_TOOL "$name"
}

# ── compaction ─────────────────────────────────────────────────────────────
# How many times this session's context has been compacted. 0 hides.
render_compaction_full() {
  [[ "$COMPACTIONS" =~ ^[0-9]+$ ]] && (( COMPACTIONS > 0 )) || return
  local word="compactions"; (( COMPACTIONS == 1 )) && word="compaction"
  paint COMPACTION "${COMPACTIONS} ${word}"
}
render_compaction_compact() {
  [[ "$COMPACTIONS" =~ ^[0-9]+$ ]] && (( COMPACTIONS > 0 )) || return
  paint COMPACTION "⟲${COMPACTIONS}"
}

# ── last_turn ──────────────────────────────────────────────────────────────
# While Claude works: how long the current turn has run.
# Between turns: how long since Claude last finished.
# The status line only redraws on activity (or on statusLine.refreshInterval),
# so the idle time is as fresh as the last redraw.
_turn_state() {
  local s=0 e=0
  [[ "$TURN_STARTED" =~ ^[0-9]+$ ]] && s=$TURN_STARTED
  [[ "$TURN_ENDED"   =~ ^[0-9]+$ ]] && e=$TURN_ENDED
  if   (( s > e )); then printf 'working %d' $(( NOW - s ))
  elif (( e > 0 )); then printf 'idle %d'    $(( NOW - e ))
  fi
}
render_last_turn_full() {
  local state secs; read -r state secs <<<"$(_turn_state)"
  case "$state" in
    working) paint LAST_TURN "turn $(_fmt_dur "$secs")" ;;
    idle)    paint LAST_TURN "last turn $(_fmt_dur "$secs") ago" ;;
  esac
}
render_last_turn_compact() {
  local state secs; read -r state secs <<<"$(_turn_state)"
  case "$state" in
    working) paint LAST_TURN "▶$(_fmt_dur "$secs")" ;;
    idle)    paint LAST_TURN "$(_fmt_dur "$secs") ago" ;;
  esac
}

# ── session_name ───────────────────────────────────────────────────────────
# .session_name is set once the session is named (/rename); hides otherwise
render_session_name_full() { [[ -z "$SESSION_NAME" ]] && return; paint SESSION_NAME "$SESSION_NAME"; }
render_session_name_compact() {
  [[ -z "$SESSION_NAME" ]] && return
  local max="${SESSION_NAME_MAX:-16}"
  if (( ${#SESSION_NAME} > max )); then
    paint SESSION_NAME "${SESSION_NAME:0:$((max - 1))}…"
  else
    paint SESSION_NAME "$SESSION_NAME"
  fi
}

# ── duration / api_time ────────────────────────────────────────────────────
# Formats milliseconds: full "1h 05m" / "4m 12s" / "37s", compact "1h05m" / "4m" / "37s"
_fmt_ms() {
  local ms=$1 mode=$2 s h m
  s=$(( ${ms%.*} / 1000 )); h=$(( s / 3600 )); m=$(( (s % 3600) / 60 )); s=$(( s % 60 ))
  if [[ "$mode" == "full" ]]; then
    if   (( h > 0 )); then printf "%dh %02dm" "$h" "$m"
    elif (( m > 0 )); then printf "%dm %02ds" "$m" "$s"
    else                   printf "%ds" "$s"
    fi
  else
    if   (( h > 0 )); then printf "%dh%02dm" "$h" "$m"
    elif (( m > 0 )); then printf "%dm" "$m"
    else                   printf "%ds" "$s"
    fi
  fi
}
render_duration_full()    { [[ -z "$DURATION_MS" ]] && return; paint DURATION "$(glyph clock)$(_fmt_ms "$DURATION_MS" full)"; }
render_duration_compact() { [[ -z "$DURATION_MS" ]] && return; paint DURATION "$(_fmt_ms "$DURATION_MS" compact)"; }
render_api_time_full() {
  [[ -z "$API_DURATION_MS" || "$API_DURATION_MS" == "0" ]] && return
  paint API_TIME "api $(_fmt_ms "$API_DURATION_MS" full)"
}
render_api_time_compact() {
  [[ -z "$API_DURATION_MS" || "$API_DURATION_MS" == "0" ]] && return
  paint API_TIME "api $(_fmt_ms "$API_DURATION_MS" compact)"
}

# ── lines ──────────────────────────────────────────────────────────────────
# Lines added/removed by Claude this session; hides until something changes
render_lines_full() {
  [[ -z "$LINES_ADDED" && -z "$LINES_REMOVED" ]] && return
  [[ "${LINES_ADDED:-0}" == "0" && "${LINES_REMOVED:-0}" == "0" ]] && return
  printf '%s %s lines' "$(paint LINES_ADDED "+${LINES_ADDED:-0}")" "$(paint LINES_REMOVED "-${LINES_REMOVED:-0}")"
}
render_lines_compact() {
  [[ -z "$LINES_ADDED" && -z "$LINES_REMOVED" ]] && return
  [[ "${LINES_ADDED:-0}" == "0" && "${LINES_REMOVED:-0}" == "0" ]] && return
  printf '%s%s' "$(paint LINES_ADDED "+${LINES_ADDED:-0}")" "$(paint LINES_REMOVED "-${LINES_REMOVED:-0}")"
}

# ── version ────────────────────────────────────────────────────────────────
render_version_full()    { [[ -z "$VERSION" ]] && return; paint VERSION "v${VERSION}"; }
render_version_compact() { [[ -z "$VERSION" ]] && return; paint VERSION "v$(printf '%s' "$VERSION" | cut -d. -f1-2)"; }

# ── fast_mode ──────────────────────────────────────────────────────────────
# Shows only while fast mode is on
render_fast_mode_full()    { [[ "$FAST_MODE" == "true" ]] && paint FAST_MODE "fast"; }
render_fast_mode_compact() { [[ "$FAST_MODE" == "true" ]] && paint FAST_MODE "$(glyph bolt)"; }

# ── output_style ───────────────────────────────────────────────────────────
# Hides for the default style
render_output_style_full() {
  [[ -z "$OUTPUT_STYLE" || "$OUTPUT_STYLE" == "default" ]] && return
  paint OUTPUT_STYLE "style: ${OUTPUT_STYLE}"
}
render_output_style_compact() {
  [[ -z "$OUTPUT_STYLE" || "$OUTPUT_STYLE" == "default" ]] && return
  paint OUTPUT_STYLE "$OUTPUT_STYLE"
}


# ── tasks ──────────────────────────────────────────────────────────────────
# Open todos, from lens-hook.sh. Falls back to the older ~/.claude/tasks.json
# written by a standalone TodoWrite hook.
_task_count() {
  if [[ -n "$HOOK_TASKS" ]]; then printf '%s' "$HOOK_TASKS"; return; fi
  local f="$HOME/.claude/tasks.json"
  [[ -f "$f" ]] && jq -r '.count // empty' "$f" 2>/dev/null
}
render_tasks_full() {
  local count; count=$(_task_count)
  [[ "$count" =~ ^[0-9]+$ ]] && (( count > 0 )) || return
  paint TASKS "$(icon tasks)${count} tasks"
}
render_tasks_compact() {
  local count; count=$(_task_count)
  [[ "$count" =~ ^[0-9]+$ ]] && (( count > 0 )) || return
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

# ── account ────────────────────────────────────────────────────────────────
# Which Claude account is logged in. Claude Code keeps it under .oauthAccount
# in ~/.claude.json ($CLAUDE_CONFIG_DIR/.claude.json when that is set); the
# status line payload doesn't carry it. That file can be large, so the parsed
# result is cached in $LENS_DIR and re-read only when the file changes.
# ACCOUNT_ALIASES maps an account to your own label and color, see the conf.
ACCT_EMAIL="" ACCT_ORG="" ACCT_ORG_ID="" ACCT_NAME="" ACCT_BILLING=""
ACCT_LABEL="" ACCT_ICON="" ACCT_COLOR="" ACCT_COLOR_SET=0 _ACCT_LOADED=0

_account_file() {
  if   [[ -n "${ACCOUNT_FILE:-}" ]];      then printf '%s' "$ACCOUNT_FILE"
  elif [[ -n "${CLAUDE_CONFIG_DIR:-}" ]]; then printf '%s' "${CLAUDE_CONFIG_DIR%/}/.claude.json"
  else                                         printf '%s' "$HOME/.claude.json"
  fi
}

_account_load() {
  (( _ACCT_LOADED )) && return
  _ACCT_LOADED=1
  local f stamp cache key line
  f=$(_account_file)
  [[ -r "$f" ]] || return
  stamp=$(stat -c '%Y %s' "$f" 2>/dev/null || stat -f '%m %z' "$f" 2>/dev/null)
  key="$f $stamp"
  # one cache per account file, so profiles in other CLAUDE_CONFIG_DIRs don't evict each other
  cache="$LENS_DIR/account-$(printf '%s' "$f" | cksum | cut -d' ' -f1).cache"
  if [[ -s "$cache" ]] && IFS= read -r line <"$cache" && [[ "$line" == "$key" ]]; then
    IFS=$'\x1f' read -r ACCT_EMAIL ACCT_ORG ACCT_ORG_ID ACCT_NAME ACCT_BILLING < <(sed -n 2p "$cache")
  else
    line=$(jq -r '.oauthAccount // {} | [.emailAddress, .organizationName,
             .organizationUuid, .displayName, .billingType]
           | map(if . == null then "" else tostring end) | join("\u001f")' "$f" 2>/dev/null) || return
    IFS=$'\x1f' read -r ACCT_EMAIL ACCT_ORG ACCT_ORG_ID ACCT_NAME ACCT_BILLING <<<"$line"
    if mkdir -p "$LENS_DIR" 2>/dev/null; then
      ( umask 077; printf '%s\n%s\n' "$key" "$line" >"$cache.$$" && mv -f "$cache.$$" "$cache" ) 2>/dev/null
    fi
  fi
  _account_alias
}

# First ACCOUNT_ALIASES line whose pattern matches the email, organization
# name or organization id wins. Line format:  pattern = Label | color
# Patterns are shell globs (*@work.com); "org:" limits a pattern to the org name.
_account_alias() {
  local line pat rest label color icon field
  [[ -z "${ACCOUNT_ALIASES:-}" || -z "$ACCT_EMAIL$ACCT_ORG$ACCT_ORG_ID" ]] && return
  while IFS= read -r line; do
    # "# " starts a comment; a bare # stays so hex colors (#268bd2) work
    line="${line%%#[[:space:]]*}"
    [[ "${line#"${line%%[![:space:]]*}"}" == \#* ]] && continue
    [[ "$line" == *=* ]] || continue
    pat="${line%%=*}"; rest="${line#*=}"
    pat="${pat#"${pat%%[![:space:]]*}"}"; pat="${pat%"${pat##*[![:space:]]}"}"
    [[ -z "$pat" ]] && continue
    label="${rest%%|*}"; color=""; icon=""
    if [[ "$rest" == *"|"* ]]; then
      color="${rest#*|}"
      if [[ "$color" == *"|"* ]]; then icon="${color#*|}"; color="${color%%|*}"; fi
    fi
    label="${label#"${label%%[![:space:]]*}"}"; label="${label%"${label##*[![:space:]]}"}"
    color="${color#"${color%%[![:space:]]*}"}"; color="${color%"${color##*[![:space:]]}"}"
    icon="${icon#"${icon%%[![:space:]]*}"}"; icon="${icon%"${icon##*[![:space:]]}"}"
    if [[ "$pat" == org:* ]]; then
      pat="${pat#org:}"
      # shellcheck disable=SC2053  # glob match is intended
      [[ -n "$ACCT_ORG" && "$ACCT_ORG" == $pat ]] || continue
    else
      local hit=0
      for field in "$ACCT_EMAIL" "$ACCT_ORG" "$ACCT_ORG_ID"; do
        # shellcheck disable=SC2053
        [[ -n "$field" && "$field" == $pat ]] && { hit=1; break; }
      done
      (( hit )) || continue
    fi
    ACCT_LABEL="$label"
    # No icon field: a label that starts with an emoji ("🏠 Privat") lends it
    if [[ -z "$icon" && "$label" == *" "* && "${label%% *}" == *[![:ascii:]]* ]]; then
      icon="${label%% *}"
    fi
    ACCT_ICON="$icon"
    if [[ -n "$color" ]]; then
      ACCT_COLOR_SET=1
      if [[ -n "${NO_COLOR:-}" ]]; then ACCT_COLOR=""; else _sgr "$color"; ACCT_COLOR="$REPLY"; fi
    fi
    return
  done <<<"$ACCOUNT_ALIASES"
}

# Personal accounts get an org named after the user ("…'s Organization");
# that name says nothing, so it's dropped from the display.
_account_org() {
  case "$ACCT_ORG" in
    *"'s Organization"|*"'s Organisation"|"$ACCT_EMAIL") ;;
    *) printf '%s' "$ACCT_ORG" ;;
  esac
}

_account_paint() {
  local text; text="$(icon account)$1"
  if (( ACCT_COLOR_SET )); then
    if [[ -n "$ACCT_COLOR" ]]; then printf '%s%s%s' "$ACCT_COLOR" "$text" "$C_RESET"
    else                            printf '%s' "$text"
    fi
  else
    paint ACCOUNT "$text"
  fi
}

# _account_text STYLE — label | email | org | email_org | name | user
_account_text() {
  local org; org=$(_account_org)
  case "$1" in
    org)       printf '%s' "${org:-$ACCT_EMAIL}" ;;
    email_org) printf '%s' "$ACCT_EMAIL${org:+ · $org}" ;;
    name)      printf '%s' "${ACCT_NAME:-$ACCT_EMAIL}" ;;
    user)      printf '%s' "${ACCT_EMAIL%%@*}" ;;
    *)         printf '%s' "$ACCT_EMAIL" ;;
  esac
}

render_account_full() {
  _account_load
  if [[ -z "$ACCT_EMAIL$ACCT_ORG" ]]; then
    [[ -n "${ANTHROPIC_API_KEY:-}" ]] && _account_paint "api key"
    return
  fi
  if [[ -n "$ACCT_LABEL" ]]; then
    case "${ACCOUNT_FULL:-icon}" in
      icon)  if [[ -n "$ACCT_ICON" ]]; then printf '%s' "$ACCT_ICON"
             else _account_paint "$ACCT_LABEL"
             fi ;;
      label) _account_paint "$ACCT_LABEL" ;;
      *)     _account_paint "$ACCT_LABEL ($ACCT_EMAIL)" ;;
    esac
  else
    case "${ACCOUNT_FULL:-icon}" in
      icon|label|label_email) _account_paint "$(_account_text email_org)" ;;
      *)                 _account_paint "$(_account_text "$ACCOUNT_FULL")" ;;
    esac
  fi
}
render_account_compact() {
  _account_load
  if [[ -z "$ACCT_EMAIL$ACCT_ORG" ]]; then
    [[ -n "${ANTHROPIC_API_KEY:-}" ]] && _account_paint "api"
    return
  fi
  if [[ -n "$ACCT_ICON" ]];  then printf '%s' "$ACCT_ICON"; return; fi
  if [[ -n "$ACCT_LABEL" ]]; then _account_paint "$ACCT_LABEL"; return; fi
  local text max="${ACCOUNT_MAX:-16}"
  text=$(_account_text "${ACCOUNT_COMPACT:-user}")
  (( ${#text} > max )) && text="${text:0:max-1}…"
  _account_paint "$text"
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
