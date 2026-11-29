#!/usr/bin/env bash
# shellcheck disable=SC1090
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

C_RESET='\033[00m'
C_USER='\033[01;32m'
C_CWD='\033[01;34m'
C_TOKEN='\033[00;33m'
C_GREEN='\033[0;32m'
C_YELLOW='\033[0;33m'
C_RED='\033[0;31m'

ESC=$(printf '\033')
strip_ansi() { printf '%s' "$1" | sed "s/${ESC}\[[0-9;]*m//g"; }

# ── user_host ──────────────────────────────────────────────────────────────
render_user_host_full() {
  printf "${C_USER}%s@%s${C_RESET}" "$(whoami)" "$(hostname -s)"
}
render_user_host_compact() {
  case "${USER_HOST_COMPACT:-short_host}" in
    user_only) printf "${C_USER}%s${C_RESET}" "$(whoami)" ;;
    initials)  printf "${C_USER}%s@%s${C_RESET}" "$(whoami | cut -c1)" "$(hostname -s | cut -c1-3)" ;;
    *)         printf "${C_USER}%s@%s${C_RESET}" "$(whoami | cut -c1)" "$(hostname -s | cut -c1-4)" ;;
  esac
}

# ── cwd ────────────────────────────────────────────────────────────────────
render_cwd_full() {
  [[ -z "$CWD" ]] && return
  printf "${C_CWD}%s${C_RESET}" "$CWD"
}
render_cwd_compact() {
  [[ -z "$CWD" ]] && return
  case "${CWD_COMPACT:-basename}" in
    tilde) printf "${C_CWD}%s${C_RESET}" "${CWD/#$HOME/\~}" ;;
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
      printf "${C_CWD}%s/%s${C_RESET}" "$short_dir" "$base"
      ;;
    *) printf "${C_CWD}%s${C_RESET}" "$(basename "$CWD")" ;;
  esac
}

# ── git ────────────────────────────────────────────────────────────────────
render_git_full() {
  [[ -z "$CWD" ]] && return
  local branch
  branch=$(git -C "$CWD" rev-parse --abbrev-ref HEAD 2>/dev/null) || return
  local dirty
  dirty=$(git -C "$CWD" status --porcelain 2>/dev/null | head -1)
  [[ -n "$dirty" ]] && branch+="*"
  printf "%s" "$branch"
}
render_git_compact() { render_git_full; }

# ── model ──────────────────────────────────────────────────────────────────
render_model_full() {
  if [[ "${MODEL_FULL:-id}" == "display_name" && -n "$MODEL_NAME" ]]; then
    printf "%s" "$MODEL_NAME"; return
  fi
  [[ -z "$MODEL" ]] && return
  printf "%s" "$MODEL"
}
render_model_compact() {
  [[ -z "$MODEL" ]] && return
  case "${MODEL_COMPACT:-family_version}" in
    full) printf "%s" "$MODEL" ;;
    display_name) printf "%s" "${MODEL_NAME:-$MODEL}" ;;
    family_version)
      local family version
      family=$(printf '%s' "$MODEL" | sed 's/claude-\([a-z]*\)-.*/\1/')
      if [[ -z "$family" || "$family" == "$MODEL" ]]; then
        printf "%s" "$MODEL"
      else
        version=$(printf '%s' "$MODEL" | sed "s/claude-${family}-//" | tr '-' '.')
        printf "%s %s" "$family" "$version"
      fi
      ;;
    *)
      local family
      family=$(printf '%s' "$MODEL" | sed 's/claude-\([a-z]*\)-.*/\1/')
      printf "%s" "$family"
      ;;
  esac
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
  printf "${C_TOKEN}%sk/%sk tokens${C_RESET}" "$used_k" "$total_k"
}
render_tokens_compact() {
  [[ -z "$TOKENS_USED" || -z "$TOKENS_MAX" ]] && return
  case "${TOKENS_COMPACT:-numbers}" in
    percent)
      local pct; pct=$(_context_pct)
      printf "${C_TOKEN}%s%%${C_RESET}" "$pct"
      ;;
    *)
      local used_k total_k
      used_k=$(awk "BEGIN {printf \"%.0f\", $TOKENS_USED / 1000}")
      total_k=$(awk "BEGIN {printf \"%.0f\", $TOKENS_MAX / 1000}")
      printf "${C_TOKEN}%sk/%sk${C_RESET}" "$used_k" "$total_k"
      ;;
  esac
}

# ── context_bar ────────────────────────────────────────────────────────────
_bar_color() {
  local pct=$1
  if   (( pct < 50 )); then printf '%s' "$C_GREEN"
  elif (( pct < 80 )); then printf '%s' "$C_YELLOW"
  else                      printf '%s' "$C_RED"
  fi
}
_bar_chars() {
  local pct=$1 width=$2
  local filled empty i bar=""
  filled=$(awk "BEGIN {n=int(($pct/100.0)*$width+0.5); print (n>$width)?$width:n}")
  empty=$(( width - filled ))
  for ((i=0; i<filled; i++)); do bar+="▓"; done
  for ((i=0; i<empty;  i++)); do bar+="░"; done
  printf '%s' "$bar"
}
render_context_bar_full() {
  local pct color bar
  pct=$(_context_pct)
  [[ -z "$pct" ]] && return
  color=$(_bar_color "$pct")
  bar=$(_bar_chars "$pct" 8)
  printf "${color}%s %s%%${C_RESET}" "$bar" "$pct"
}
render_context_bar_compact() {
  local pct color
  pct=$(_context_pct)
  [[ -z "$pct" ]] && return
  color=$(_bar_color "$pct")
  case "${CONTEXT_BAR_COMPACT:-percent}" in
    bar) printf "${color}%s${C_RESET}" "$(_bar_chars "$pct" 4)" ;;
    *)   printf "${color}%s%%${C_RESET}" "$pct" ;;
  esac
}

# ── cost ───────────────────────────────────────────────────────────────────
# Uses pre-calculated .cost.total_cost_usd from Claude Code payload
render_cost_full()    { [[ -z "$COST_USD" ]] && return; printf "~\$%.2f" "$COST_USD"; }
render_cost_compact() { [[ -z "$COST_USD" ]] && return; printf "\$%.2f" "$COST_USD"; }

# ── session_id ─────────────────────────────────────────────────────────────
render_session_id_full()    { [[ -z "$SESSION" ]] && return; printf "#%s" "${SESSION:0:6}"; }
render_session_id_compact() { [[ -z "$SESSION" ]] && return; printf "#%s" "${SESSION:0:4}"; }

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
    plan)              printf "${C_YELLOW}plan mode${C_RESET}" ;;
    acceptEdits)       printf "${C_YELLOW}accept edits${C_RESET}" ;;
    bypassPermissions) printf "${C_RED}bypass perms${C_RESET}" ;;
    auto)              printf "${C_YELLOW}auto mode${C_RESET}" ;;
    dontAsk)           printf "${C_YELLOW}don't ask${C_RESET}" ;;
    *)                 printf "%s" "$PERM_MODE" ;;
  esac
}
render_permission_compact() {
  case "$PERM_MODE" in
    ""|default)        return ;;
    plan)              printf "${C_YELLOW}plan${C_RESET}" ;;
    acceptEdits)       printf "${C_YELLOW}edits${C_RESET}" ;;
    bypassPermissions) printf "${C_RED}bypass${C_RESET}" ;;
    auto)              printf "${C_YELLOW}auto${C_RESET}" ;;
    dontAsk)           printf "${C_YELLOW}noask${C_RESET}" ;;
    *)                 printf "%s" "$PERM_MODE" ;;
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
  printf "${C_RED}⏸ needs permission%s${C_RESET}" "$age"
}
render_waiting_compact() {
  [[ "$WAITING" == "true" ]] || return
  printf "${C_RED}⏸ perm${C_RESET}"
}

# ── last_tool ──────────────────────────────────────────────────────────────
# Most recent tool call, e.g. Bash(npm test) or Read(statusline.conf).
render_last_tool_full() {
  [[ -z "$LAST_TOOL" ]] && return
  local name="$LAST_TOOL" detail="$LAST_TOOL_DETAIL"
  [[ "$name" == mcp__* ]] && name="${name##*__}"
  local max="${LAST_TOOL_MAX:-30}"
  (( ${#detail} > max )) && detail="${detail:0:max-1}…"
  if [[ -n "$detail" ]]; then printf "%s(%s)" "$name" "$detail"
  else                        printf "%s" "$name"
  fi
}
render_last_tool_compact() {
  [[ -z "$LAST_TOOL" ]] && return
  local name="$LAST_TOOL"
  [[ "$name" == mcp__* ]] && name="${name##*__}"
  printf "%s" "$name"
}

# ── compaction ─────────────────────────────────────────────────────────────
# How many times this session's context has been compacted. 0 hides.
render_compaction_full() {
  [[ "$COMPACTIONS" =~ ^[0-9]+$ ]] && (( COMPACTIONS > 0 )) || return
  local word="compactions"; (( COMPACTIONS == 1 )) && word="compaction"
  printf "%d %s" "$COMPACTIONS" "$word"
}
render_compaction_compact() {
  [[ "$COMPACTIONS" =~ ^[0-9]+$ ]] && (( COMPACTIONS > 0 )) || return
  printf "⟲%d" "$COMPACTIONS"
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
    working) printf "turn %s" "$(_fmt_dur "$secs")" ;;
    idle)    printf "last turn %s ago" "$(_fmt_dur "$secs")" ;;
  esac
}
render_last_turn_compact() {
  local state secs; read -r state secs <<<"$(_turn_state)"
  case "$state" in
    working) printf "▶%s" "$(_fmt_dur "$secs")" ;;
    idle)    printf "%s ago" "$(_fmt_dur "$secs")" ;;
  esac
}

# ── session_name ───────────────────────────────────────────────────────────
# .session_name is set once the session is named (/rename); hides otherwise
render_session_name_full() { [[ -z "$SESSION_NAME" ]] && return; printf "%s" "$SESSION_NAME"; }
render_session_name_compact() {
  [[ -z "$SESSION_NAME" ]] && return
  local max="${SESSION_NAME_MAX:-16}"
  if (( ${#SESSION_NAME} > max )); then
    printf "%s…" "${SESSION_NAME:0:$((max - 1))}"
  else
    printf "%s" "$SESSION_NAME"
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
render_duration_full()    { [[ -z "$DURATION_MS" ]] && return; printf "⏱ %s" "$(_fmt_ms "$DURATION_MS" full)"; }
render_duration_compact() { [[ -z "$DURATION_MS" ]] && return; _fmt_ms "$DURATION_MS" compact; }
render_api_time_full() {
  [[ -z "$API_DURATION_MS" || "$API_DURATION_MS" == "0" ]] && return
  printf "api %s" "$(_fmt_ms "$API_DURATION_MS" full)"
}
render_api_time_compact() {
  [[ -z "$API_DURATION_MS" || "$API_DURATION_MS" == "0" ]] && return
  printf "api %s" "$(_fmt_ms "$API_DURATION_MS" compact)"
}

# ── lines ──────────────────────────────────────────────────────────────────
# Lines added/removed by Claude this session; hides until something changes
render_lines_full() {
  [[ -z "$LINES_ADDED" && -z "$LINES_REMOVED" ]] && return
  [[ "${LINES_ADDED:-0}" == "0" && "${LINES_REMOVED:-0}" == "0" ]] && return
  printf "${C_GREEN}+%s${C_RESET} ${C_RED}-%s${C_RESET} lines" "${LINES_ADDED:-0}" "${LINES_REMOVED:-0}"
}
render_lines_compact() {
  [[ -z "$LINES_ADDED" && -z "$LINES_REMOVED" ]] && return
  [[ "${LINES_ADDED:-0}" == "0" && "${LINES_REMOVED:-0}" == "0" ]] && return
  printf "${C_GREEN}+%s${C_RESET}${C_RED}-%s${C_RESET}" "${LINES_ADDED:-0}" "${LINES_REMOVED:-0}"
}

# ── version ────────────────────────────────────────────────────────────────
render_version_full()    { [[ -z "$VERSION" ]] && return; printf "v%s" "$VERSION"; }
render_version_compact() { [[ -z "$VERSION" ]] && return; printf "v%s" "$(printf '%s' "$VERSION" | cut -d. -f1-2)"; }

# ── fast_mode ──────────────────────────────────────────────────────────────
# Shows only while fast mode is on
render_fast_mode_full()    { [[ "$FAST_MODE" == "true" ]] && printf "fast"; }
render_fast_mode_compact() { [[ "$FAST_MODE" == "true" ]] && printf "⚡"; }

# ── output_style ───────────────────────────────────────────────────────────
# Hides for the default style
render_output_style_full() {
  [[ -z "$OUTPUT_STYLE" || "$OUTPUT_STYLE" == "default" ]] && return
  printf "style: %s" "$OUTPUT_STYLE"
}
render_output_style_compact() {
  [[ -z "$OUTPUT_STYLE" || "$OUTPUT_STYLE" == "default" ]] && return
  printf "%s" "$OUTPUT_STYLE"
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
  printf "%d tasks" "$count"
}
render_tasks_compact() {
  local count; count=$(_task_count)
  [[ "$count" =~ ^[0-9]+$ ]] && (( count > 0 )) || return
  printf "%d" "$count"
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
  local color; color=$(_bar_color "$pct_int")
  local bar;   bar=$(_bar_chars "$pct_int" 6)
  printf "${color}%s %s%% %s${C_RESET}" "$bar" "$pct_fmt" "$(_rate_label)"
}
render_rate_limit_compact() {
  local pct; pct=$(_rate_pct)
  [[ -z "$pct" ]] && return
  local pct_int; pct_int=$(awk "BEGIN {printf \"%.0f\", $pct}")
  local pct_fmt; pct_fmt=$(awk "BEGIN {printf \"%.2f\", $pct}")
  local color; color=$(_bar_color "$pct_int")
  local bar;   bar=$(_bar_chars "$pct_int" 6)
  printf "${color}%s %s%%w${C_RESET}" "$bar" "$pct_fmt"
}

# ── badges ─────────────────────────────────────────────────────────────────
render_badges_full() {
  local parts=() result="" sep=""
  case "$EFFORT" in
    high)   parts+=("high-effort") ;;
    medium) parts+=("med-effort") ;;
  esac
  [[ "$THINKING" == "true" ]] && parts+=("thinking")
  [[ ${#parts[@]} -eq 0 ]] && return
  for p in "${parts[@]}"; do result+="${sep}${p}"; sep=" · "; done
  printf "%s" "$result"
}
render_badges_compact() {
  local out=""
  case "$EFFORT" in
    high)   out+="🔥" ;;
    medium) out+="◈" ;;
  esac
  [[ "$THINKING" == "true" ]] && out+="🤔"
  [[ -z "$out" ]] && return
  printf "%s" "$out"
}

# ── workspace ──────────────────────────────────────────────────────────────
render_workspace_full() {
  [[ -z "$WORKSPACE_DIR" ]] && return
  printf "${C_CWD}%s${C_RESET}" "${WORKSPACE_DIR/#$HOME/\~}"
}
render_workspace_compact() {
  [[ -z "$WORKSPACE_DIR" ]] && return
  printf "${C_CWD}%s${C_RESET}" "$(basename "$WORKSPACE_DIR")"
}

# ── assembly ───────────────────────────────────────────────────────────────
assemble() {
  local mode=$1
  local parts=() mod val result="" sep=""
  for mod in ${MODULES}; do
    [[ "$mod" =~ ^[a-z_]+$ ]] || continue
    val=$(render_${mod}_${mode} 2>/dev/null)
    [[ -n "$val" ]] && parts+=("$val")
  done
  for val in "${parts[@]}"; do
    result+="${sep}${val}"
    sep="${SEPARATOR}"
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
