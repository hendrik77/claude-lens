#!/usr/bin/env bash
# claude-lens status line for Claude Code. Reads the status line JSON on stdin
# and prints one or two lines. Needs bash 3.2+, jq 1.6+ and (for the git
# module) git. See modules.md for the modules and statusline.conf.example for
# the settings.
#
# This file is meant to be sourced as a library (tests, preview): nothing runs
# until `main` is called, and `main` is called only when the file is executed.
#
# Layout of the file (ADR-0002: one file, append-only regions):
#   >>> lens:<name> ... <<< lens:<name>   regions that tasks append to; each
#   task edits only its own region and adds to the shared lists
#   pipeline: lens_init_env -> lens_load_global -> lens_read_payload ->
#             lens_load_project -> lens_apply_preset -> lens_apply_defaults ->
#             lens_theme -> lens_colours -> lens_render
#
# Bash 3.2 rules (ADR-0003): no associative arrays, mapfile, ${x,,}, [[ -v ]],
# negative indices, declare -g, printf %()T; no awk; no float arithmetic (it is
# locale dependent): numbers arrive from jq as integers (*_I, *_X100).
# shellcheck disable=SC1090,SC2034,SC2153  # conf and payload set variables dynamically; T_* are read indirectly

CLAUDE_LENS_VERSION=1.4.0

ESC=$'\033'
C_RESET="${ESC}[00m"

# Regexes live in variables: how bash 3.2 and 5 parse =~ with ; ( | written
# inline differs (ADR-0003).
_RE_UINT='^[0-9]+$'
_RE_INT='^-?[0-9]+$'
_RE_UINT18='^[0-9]{1,18}$'
_RE_INT15='^-?[0-9]{1,15}$'
_RE_NAME='^[A-Za-z_][A-Za-z0-9_]*$'
_RE_SGR='^[0-9]+(;[0-9]+)*$'
_RE_FAMILY='claude-([a-z]*)-(.*)$'

# ── regions shared with later tasks (append only) ──────────────────────────
# Color roles: one per colored module, plus SEPARATOR and the OK/WARN/CRIT
# levels used by context_bar and rate_limit.
# >>> lens:color-roles
COLOR_ROLES="USER_HOST WORKSPACE CWD GIT MODEL TOKENS COST SESSION_ID SESSION_NAME TASKS BADGES
  PERMISSION WAITING LAST_TOOL COMPACTION LAST_TURN DURATION API_TIME LINES_ADDED LINES_REMOVED
  VERSION FAST_MODE OUTPUT_STYLE SEPARATOR OK WARN CRIT
  GIT_DIRTY CACHE ACCOUNT"
# <<< lens:color-roles

# Settings table, one "KEY|type|project_ok" line per key. Types: modules,
# enum:a,b, int, decimal, color, text, bool. project_ok=1 means a per-project
# file may set the key. COLOR_<ROLE> keys (type color, project_ok 1) are derived
# from COLOR_ROLES and are not listed.
CONF_SCHEMA=""
# >>> lens:conf-schema
CONF_SCHEMA+=$'MODULES|modules|1\n'
CONF_SCHEMA+=$'SEPARATOR|text|1\n'
CONF_SCHEMA+=$'MAX_WIDTH|int|1\n'
CONF_SCHEMA+=$'SECOND_LINE_BREAK|int|1\n'
CONF_SCHEMA+=$'USER_HOST_COMPACT|enum:short_host,user_only,initials|1\n'
CONF_SCHEMA+=$'CWD_COMPACT|enum:basename,tilde,short|1\n'
CONF_SCHEMA+=$'MODEL_FULL|enum:id,display_name|1\n'
CONF_SCHEMA+=$'MODEL_COMPACT|enum:family_version,family,full,display_name|1\n'
CONF_SCHEMA+=$'SESSION_NAME_MAX|int|1\n'
CONF_SCHEMA+=$'CONTEXT_BAR_COMPACT|enum:percent,bar|1\n'
CONF_SCHEMA+=$'TOKENS_COMPACT|enum:numbers,percent|1\n'
CONF_SCHEMA+=$'RATE_LIMIT_WINDOW|enum:seven_day,five_hour,both,max|1\n'
CONF_SCHEMA+=$'LAST_TOOL_MAX|int|1\n'
CONF_SCHEMA+=$'THEME|enum:default,mono,solarized,nerd-font|1\n'
CONF_SCHEMA+=$'ICONS|enum:none,nerd|1\n'
CONF_SCHEMA+=$'NO_EMOJI|bool|1\n'
CONF_SCHEMA+=$'BAR_FILLED|text|1\n'
CONF_SCHEMA+=$'BAR_EMPTY|text|1\n'
CONF_SCHEMA+=$'BAR_WARN|int|0\n'
CONF_SCHEMA+=$'BAR_CRIT|int|0\n'
CONF_SCHEMA+=$'COST_WARN|decimal|0\n'
CONF_SCHEMA+=$'COST_CRIT|decimal|0\n'
CONF_SCHEMA+=$'COST_SCOPE|enum:session,day|0\n'
CONF_SCHEMA+=$'COST_DAILY_BUDGET|decimal|0\n'
CONF_SCHEMA+=$'COST_BUDGET_WARN|int|0\n'
CONF_SCHEMA+=$'COST_BUDGET_CRIT|int|0\n'
CONF_SCHEMA+=$'RATE_WARN|int|0\n'
CONF_SCHEMA+=$'RATE_CRIT|int|0\n'
CONF_SCHEMA+=$'RATE_LIMIT_RESET|bool|1\n'
CONF_SCHEMA+=$'RATE_LIMIT_DECIMALS|int|1\n'
CONF_SCHEMA+=$'PRESET|enum:minimal,coder,power-user,power_user|1\n'
CONF_SCHEMA+=$'MODULES_ADD|modules|1\n'
CONF_SCHEMA+=$'MODULES_REMOVE|modules|1\n'
CONF_SCHEMA+=$'CONTEXT_BAR_SHOW_AT|decimal|0\n'
CONF_SCHEMA+=$'TOKENS_SHOW_AT|decimal|0\n'
CONF_SCHEMA+=$'RATE_LIMIT_SHOW_AT|decimal|0\n'
CONF_SCHEMA+=$'COST_SHOW_AT|decimal|0\n'
CONF_SCHEMA+=$'LAST_TURN_SHOW_AT|int|0\n'
CONF_SCHEMA+=$'ALERT_CONTEXT|int|0\n'
CONF_SCHEMA+=$'ALERT_CONTEXT_CRIT|int|0\n'
CONF_SCHEMA+=$'ALERT_TURN_SECS|int|0\n'
CONF_SCHEMA+=$'ALERT_TURN_SECS_CRIT|int|0\n'
CONF_SCHEMA+=$'ALERT_RATE|int|0\n'
CONF_SCHEMA+=$'ALERT_RATE_CRIT|int|0\n'
CONF_SCHEMA+=$'ALERT_COST|decimal|0\n'
CONF_SCHEMA+=$'ALERT_COST_CRIT|decimal|0\n'
CONF_SCHEMA+=$'ALERT_CACHE_SECS|int|0\n'
CONF_SCHEMA+=$'ALERT_CACHE_SECS_CRIT|int|0\n'
CONF_SCHEMA+=$'GIT_CACHE_TTL|int|0\n'
CONF_SCHEMA+=$'GIT_UNTRACKED|bool|1\n'
CONF_SCHEMA+=$'GIT_AHEAD_BEHIND|bool|1\n'
CONF_SCHEMA+=$'GIT_DIRTY_SYMBOL|text|1\n'
CONF_SCHEMA+=$'GIT_AHEAD_SYMBOL|text|1\n'
CONF_SCHEMA+=$'GIT_BEHIND_SYMBOL|text|1\n'
CONF_SCHEMA+=$'GIT_BRANCH_MAX|int|1\n'
CONF_SCHEMA+=$'ACCOUNT_FULL|enum:icon,label_email,label,email,email_org,org,name,user|1\n'
CONF_SCHEMA+=$'ACCOUNT_COMPACT|enum:user,email,org,name,email_org,label_email|1\n'
CONF_SCHEMA+=$'ACCOUNT_MAX|int|1\n'
CONF_SCHEMA+=$'ACCOUNT_ALIASES|text|0\n'
CONF_SCHEMA+=$'ACCOUNT_FILE|text|0\n'
# <<< lens:conf-schema

# _schema_lookup KEY -> SCHEMA_TYPE, SCHEMA_PROJECT; status 1 if KEY is unknown
_schema_lookup() {
  local line k
  SCHEMA_TYPE="" SCHEMA_PROJECT=""
  case "$1" in
    COLOR_*)
      k=${1#COLOR_}
      case " ${COLOR_ROLES//$'\n'/ } " in
        *" $k "*) SCHEMA_TYPE=color SCHEMA_PROJECT=1; return 0 ;;
      esac
      return 1 ;;
  esac
  while IFS= read -r line; do
    [[ "$line" == "$1|"* ]] || continue
    line=${line#*|}
    SCHEMA_TYPE=${line%%|*}
    SCHEMA_PROJECT=${line#*|}
    return 0
  done <<<"$CONF_SCHEMA"
  return 1
}

# ── helpers ────────────────────────────────────────────────────────────────
# Helpers named _x return their result in REPLY (no subshell); the public
# `paint`, `icon` and `glyph` print to stdout for use in config functions.

# _def KEY VALUE: set KEY only if it is empty or unset. COLOR_* keys are set
# only if not declared at all (an empty COLOR_X means "no color").
_def() {
  [[ "$1" =~ $_RE_NAME ]] || return 1
  case "$1" in
    COLOR_*) declare -p "$1" >/dev/null 2>&1 && return 0 ;;
    *)       [[ -z "${!1}" ]] || return 0 ;;
  esac
  printf -v "$1" '%s' "$2"
}

# _int_or KEY DEFAULT: KEY must be a non-negative integer, else DEFAULT.
_int_or() {
  if [[ "${!1}" =~ $_RE_UINT18 ]]; then printf -v "$1" '%s' "$((10#${!1}))"
  else printf -v "$1" '%s' "$2"
  fi
}

# _fmt_fixed X100 DECIMALS -> REPLY: an integer holding value*100 as a decimal
# string with DECIMALS places (0, 1 or 2; more are zero padded). Rounds half
# up. No float math, so the locale cannot change the result. Status 1 and an
# empty REPLY for anything that is not an integer (e.g. 1e-05).
_fmt_fixed() {
  local x=$1 d=${2:-2} neg="" int frac
  REPLY=""
  [[ "$x" =~ $_RE_INT ]] || return 1
  if [[ "$x" == -* ]]; then neg=-; x=${x#-}; fi
  x=$((10#$x))
  case "$d" in
    0) int=$(( (x + 50) / 100 )); frac="" ;;
    1) x=$(( (x + 5) / 10 )); int=$(( x / 10 )); frac=".$(( x % 10 ))" ;;
    *) int=$(( x / 100 )); printf -v frac '.%02d' $(( x % 100 ))
       while (( d > 2 )); do frac="${frac}0"; d=$(( d - 1 )); done ;;
  esac
  (( int == 0 )) && [[ "$frac" =~ ^[.0]*$ ]] && neg=""
  REPLY="${neg}${int}${frac}"
}

# _fmt_dur SECONDS -> REPLY: 42s · 7m · 1h05m · 3d
_fmt_dur() {
  local t=$1
  (( t < 0 )) && t=0
  if   (( t < 60 ));    then REPLY="${t}s"
  elif (( t < 3600 ));  then REPLY="$(( t / 60 ))m"
  elif (( t < 86400 )); then printf -v REPLY '%dh%02dm' $(( t / 3600 )) $(( t % 3600 / 60 ))
  else                       REPLY="$(( t / 86400 ))d"
  fi
}

# _fmt_ms MS MODE -> REPLY. full: "1h 05m" / "4m 12s" / "37s"; compact: "1h05m" / "4m" / "37s"
_fmt_ms() {
  local s=$(( $1 / 1000 )) mode=$2 h m
  h=$(( s / 3600 )); m=$(( (s % 3600) / 60 )); s=$(( s % 60 ))
  if [[ "$mode" == "full" ]]; then
    if   (( h > 0 )); then printf -v REPLY '%dh %02dm' "$h" "$m"
    elif (( m > 0 )); then printf -v REPLY '%dm %02ds' "$m" "$s"
    else                   REPLY="${s}s"
    fi
  else
    if   (( h > 0 )); then printf -v REPLY '%dh%02dm' "$h" "$m"
    elif (( m > 0 )); then REPLY="${m}m"
    else                   REPLY="${s}s"
    fi
  fi
}

# _bar_level PCT -> REPLY: the color role for a usage percentage
_bar_level() {
  if   (( $1 < BAR_WARN )); then REPLY=OK
  elif (( $1 < BAR_CRIT )); then REPLY=WARN
  else                           REPLY=CRIT
  fi
}

# _bar_chars PCT WIDTH -> REPLY: filled/empty bar characters (rounds half up)
_bar_chars() {
  local pct=$1 width=$2 filled i bar=""
  (( pct < 0 )) && pct=0
  filled=$(( (pct * width * 2 + 100) / 200 ))
  (( filled > width )) && filled=$width
  for (( i = 0; i < filled; i++ )); do bar+="$BAR_FILLED"; done
  for (( ; i < width; i++ )); do bar+="$BAR_EMPTY"; done
  REPLY=$bar
}

# Is the locale UTF-8? Then ${#x} counts characters. In the C locale it counts
# bytes, so lengths and cuts go through _vlen/_trunc.
_detect_utf8() {
  local probe=$'\xc3\xa9'
  if (( ${#probe} == 1 )); then _UTF8=1; else _UTF8=0; fi
}
_detect_utf8

# _vlen STRING -> REPLY: length in characters (UTF-8 continuation bytes are
# not counted in a byte locale)
_vlen() {
  local s=$1 cont
  if (( _UTF8 )) || [[ "$s" != *[$'\x80'-$'\xff']* ]]; then REPLY=${#s}; return 0; fi
  cont=${s//[!$'\x80'-$'\xbf']/}
  REPLY=$(( ${#s} - ${#cont} ))
}

# _trunc STRING N -> REPLY: the first N units (characters; bytes in a byte
# locale) without cutting a UTF-8 character in half.
_trunc() {
  local s=$1 n=$2 t rest lead k=0 need=1
  (( n < 0 )) && n=0
  t=${s:0:n}
  if (( ! _UTF8 )) && [[ "$t" != "$s" ]]; then
    rest=$t
    while [[ "$rest" == *[$'\x80'-$'\xbf'] ]] && (( k < 4 )); do rest=${rest%?}; k=$(( k + 1 )); done
    lead=${rest: -1}
    case "$lead" in
      [$'\xc0'-$'\xdf']) need=2 ;;
      [$'\xe0'-$'\xef']) need=3 ;;
      [$'\xf0'-$'\xf7']) need=4 ;;
    esac
    if (( need > 1 )); then
      (( k + 1 < need )) && t=${rest%?}
    elif (( k > 0 )); then
      t=$rest
    fi
  fi
  REPLY=$t
}

# _strip_ansi STRING -> REPLY: STRING without SGR color sequences (ESC [ digits
# and ; m), in pure bash. A loop over the sequences: extglob substitution is
# quadratic on long strings.
_strip_ansi() {
  local s=$1 out="" digits
  while [[ "$s" == *"${ESC}["* ]]; do
    out+=${s%%"${ESC}["*}
    s=${s#*"${ESC}["}
    digits=${s%%[!0-9;]*}
    s=${s#"$digits"}
    if [[ "$s" == m* ]]; then s=${s#m}; else out+="${ESC}[${digits}"; fi
  done
  REPLY="${out}${s}"
}

# _basename / _dirname PATH -> REPLY, like the commands (trailing slashes ignored)
_basename() {
  local p=$1
  while [[ "$p" == */ && ${#p} -gt 1 ]]; do p=${p%/}; done
  if [[ "$p" == "/" ]]; then REPLY=/; else REPLY=${p##*/}; fi
}
_dirname() {
  local p=$1
  while [[ "$p" == */ && ${#p} -gt 1 ]]; do p=${p%/}; done
  if [[ "$p" != */* ]]; then REPLY=.; return 0; fi
  p=${p%/*}
  while [[ "$p" == */ ]]; do p=${p%/}; done
  REPLY=${p:-/}
}

# _tilde PATH -> REPLY: PATH with a leading $HOME shown as ~ (explicit prefix
# test: bash 3.2 and 5 disagree on a backslash-tilde in ${x/#pat/\~}).
_tilde() {
  local rest=${1#"$HOME"}
  if [[ -n "$HOME" && "$1" == "$HOME"* ]]; then REPLY="~${rest}"
  else REPLY=$1
  fi
}

# Only plain ids may name files (no pattern ranges: they depend on the locale).
_safe_id() {
  [[ -n "$1" && "$1" != *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-]* ]]
}

# Turn a color spec into an escape sequence; result in REPLY ("" for none).
# Specs are space-separated words: a color name (red, bright_blue, on_black),
# an attribute (bold, dim, italic, underline, reverse), a hex color (#268bd2),
# a raw SGR code (01;32 or 38;5;136), or "none".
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
      *) [[ "$word" =~ $_RE_SGR ]] && c="$word" ;;
    esac
    [[ -n "$c" ]] && codes+="${codes:+;}$c"
  done
  [[ -n "$codes" ]] && REPLY="${ESC}[${codes}m"
}

# _paint ROLE TEXT -> REPLY: TEXT in the role's color (plain if it has none)
_paint() {
  local v="CLR_$1"
  if [[ -n "${!v}" ]]; then REPLY="${!v}$2${C_RESET}"
  else REPLY=$2
  fi
}

# _icon NAME -> REPLY: Nerd Font glyph plus a space when ICONS=nerd, else ""
_icon() {
  REPLY=""
  [[ "$ICONS" == "nerd" ]] || return 0
  case "$1" in
    user)    REPLY=$'\xef\x80\x87 ' ;;  # nf-fa-user
    folder)  REPLY=$'\xef\x81\xbb ' ;;  # nf-fa-folder
    git)     REPLY=$'\xee\x82\xa0 ' ;;  # powerline branch
    model)   REPLY=$'\xef\x8b\x9b ' ;;  # nf-fa-microchip
    tokens)  REPLY=$'\xef\x87\x80 ' ;;  # nf-fa-database
    tasks)   REPLY=$'\xef\x82\xae ' ;;  # nf-fa-tasks
    account) REPLY=$'\xef\x8a\xbd ' ;;  # nf-fa-user_circle_o
  esac
}

# _glyph NAME -> REPLY: status symbol for the current mode, with a trailing
# space where it prefixes text: Nerd Font (ICONS=nerd), plain text
# (NO_EMOJI=1) or emoji.
_glyph() {
  local nerd text emoji
  REPLY=""
  case "$1" in
    pause) nerd=$'\xef\x81\x8c ' text="! "  emoji="⏸ " ;;  # nf-fa-pause
    clock) nerd=$'\xef\x80\x97 ' text=""    emoji="⏱ " ;;  # nf-fa-clock_o
    bolt)  nerd=$'\xef\x83\xa7'  text="F"   emoji="⚡" ;;  # nf-fa-bolt
    *) return 0 ;;
  esac
  if   [[ "$ICONS" == "nerd" ]]; then REPLY=$nerd
  elif [[ "$NO_EMOJI" == "1" ]]; then REPLY=$text
  else                                REPLY=$emoji
  fi
}

# Public, stdout-printing forms for functions written in statusline.conf.
paint()      { _paint "$@"; printf '%s' "$REPLY"; }
icon()       { _icon "$@"; printf '%s' "$REPLY"; }
glyph()      { _glyph "$@"; printf '%s' "$REPLY"; }
strip_ansi() { _strip_ansi "$1"; printf '%s' "$REPLY"; }
# lens_builtin MODULE MODE: print the built-in rendering (for config overrides)
lens_builtin() {
  declare -F "_mod_${1}_${2}" >/dev/null || return 1
  REPLY=""
  "_mod_${1}_${2}" 2>/dev/null
  printf '%s' "$REPLY"
}

# ── themes ─────────────────────────────────────────────────────────────────
_theme_default() {
  T_USER_HOST="01;32"; T_WORKSPACE="01;34"; T_CWD="01;34"; T_TOKENS="00;33"
  T_GIT=""; T_MODEL=""; T_COST=""; T_SESSION_ID=""; T_SESSION_NAME=""; T_TASKS=""; T_BADGES=""
  T_PERMISSION="0;33"; T_WAITING="0;31"; T_LAST_TOOL=""; T_COMPACTION=""; T_LAST_TURN=""
  T_DURATION=""; T_API_TIME=""; T_LINES_ADDED="0;32"; T_LINES_REMOVED="0;31"
  T_VERSION=""; T_FAST_MODE=""; T_OUTPUT_STYLE=""
  T_CACHE="dim"; T_ACCOUNT="0;36"; T_SEPARATOR=""; T_OK="0;32"; T_WARN="0;33"; T_CRIT="0;31"
}
_theme_mono() {
  # No colors; bars use attributes so the warning levels stay visible.
  T_USER_HOST="bold"; T_WORKSPACE="bold"; T_CWD="bold"; T_TOKENS=""
  T_GIT=""; T_MODEL=""; T_COST=""; T_SESSION_ID="dim"; T_SESSION_NAME=""; T_TASKS=""; T_BADGES=""
  T_PERMISSION="bold"; T_WAITING="bold reverse"; T_LAST_TOOL=""; T_COMPACTION=""; T_LAST_TURN="dim"
  T_DURATION="dim"; T_API_TIME="dim"; T_LINES_ADDED=""; T_LINES_REMOVED=""
  T_VERSION="dim"; T_FAST_MODE="bold"; T_OUTPUT_STYLE=""
  T_CACHE="dim"; T_ACCOUNT="bold"; T_SEPARATOR="dim"; T_OK=""; T_WARN="bold"; T_CRIT="bold reverse"
}
_theme_solarized() {
  # Solarized accents (256-color approximations, readable on dark and light)
  T_USER_HOST="38;5;64"; T_WORKSPACE="1;38;5;33"; T_CWD="1;38;5;33"
  T_GIT="38;5;61"; T_MODEL="38;5;37"; T_TOKENS="38;5;136"; T_COST="38;5;125"
  T_SESSION_ID="38;5;244"; T_SESSION_NAME="38;5;37"; T_TASKS="38;5;166"; T_BADGES="38;5;166"
  T_PERMISSION="38;5;136"; T_WAITING="38;5;160"; T_LAST_TOOL="38;5;61"; T_COMPACTION="38;5;166"
  T_LAST_TURN="38;5;244"; T_DURATION="38;5;244"; T_API_TIME="38;5;244"
  T_LINES_ADDED="38;5;64"; T_LINES_REMOVED="38;5;160"
  T_VERSION="38;5;244"; T_FAST_MODE="38;5;166"; T_OUTPUT_STYLE="38;5;61"
  T_CACHE="38;5;244"; T_ACCOUNT="38;5;37"; T_SEPARATOR="38;5;240"; T_OK="38;5;64"; T_WARN="38;5;136"; T_CRIT="38;5;160"
}
_theme_nerd_font() {
  # Default colors plus Nerd Font icons and solid bars (needs a Nerd Font)
  _theme_default
  T_GIT="0;35"; T_MODEL="0;36"
  T_ICONS=nerd; T_BAR_FILLED="█"; T_BAR_EMPTY="░"
}

# ── modules ────────────────────────────────────────────────────────────────
# Each built-in is `_mod_<name>_<full|compact>`: it leaves its text in REPLY
# ("" hides the module) and prints nothing, so rendering needs no subshell.
# A function `render_<name>_<mode>` (defined in statusline.conf) replaces the
# built-in and prints its text to stdout; see modules.md.
# >>> lens:modules (one section per module or feature; append new sections)

# ── user_host ──────────────────────────────────────────────────────────────
# $USER and $HOSTNAME avoid two forks; the commands are only a fallback.
_ident() {
  [[ -n "$_ID_DONE" ]] && return 0
  _ID_DONE=1
  _USER=${USER:-${LOGNAME:-}}
  [[ -n "$_USER" ]] || _USER=$(whoami 2>/dev/null)
  _HOST=${HOSTNAME:-}
  [[ -n "$_HOST" ]] || _HOST=$(hostname -s 2>/dev/null)
  _HOST=${_HOST%%.*}
}
_mod_user_host_full() {
  _ident; _icon user
  _paint USER_HOST "${REPLY}${_USER}@${_HOST}"
}
_mod_user_host_compact() {
  local text
  _ident
  case "$USER_HOST_COMPACT" in
    user_only) text=$_USER ;;
    initials)  text="${_USER:0:1}@${_HOST:0:3}" ;;
    *)         text="${_USER:0:1}@${_HOST:0:4}" ;;
  esac
  _icon user
  _paint USER_HOST "${REPLY}${text}"
}

# ── cwd ────────────────────────────────────────────────────────────────────
_mod_cwd_full() {
  REPLY=""
  [[ -z "$CWD" ]] && return 0
  _icon folder
  _paint CWD "${REPLY}${CWD}"
}
_mod_cwd_compact() {
  REPLY=""
  [[ -z "$CWD" ]] && return 0
  local text rel base dir rest seg out
  case "$CWD_COMPACT" in
    tilde) _tilde "$CWD"; text=$REPLY ;;
    short)
      _tilde "$CWD"; rel=$REPLY
      _basename "$rel"; base=$REPLY
      _dirname "$rel"; dir=$REPLY
      # first segment whole, every later one cut to its first character
      rest=$dir
      if [[ "$rest" == */* ]]; then
        out=${rest%%/*}; rest=${rest#*/}
        while :; do
          seg=${rest%%/*}
          out+="/${seg:0:1}"
          [[ "$rest" == */* ]] || break
          rest=${rest#*/}
        done
      else
        out=$rest
      fi
      text="${out}/${base}"
      ;;
    *) _basename "$CWD"; text=$REPLY ;;
  esac
  _icon folder
  _paint CWD "${REPLY}${text}"
}

# ── git ────────────────────────────────────────────────────────────────────
# One `git status --porcelain=v2 --branch` per refresh, cached for GIT_CACHE_TTL
# seconds in $LENS_CACHE/git-<hash of CWD> (ADR-0007). A cache hit forks nothing.
# GIT_OPTIONAL_LOCKS=0 is `git --no-optional-locks` (git 2.15+; older git
# ignores the variable): a status line must not take the index lock.
# `-c core.fsmonitor=`: a repo's fsmonitor hook must not run from here.

# _git_key STRING -> REPLY: 16 hex digits, two 32-bit rolling hashes in pure
# bash (no cksum fork). Collisions are caught by the cwd stored in the entry.
_git_key() {
  local s=$1 i c o h1=5381 h2=0
  for (( i = 0; i < ${#s}; i++ )); do
    c=${s:i:1}
    printf -v o '%d' "'$c"
    h1=$(( (h1 * 33 + o) & 0xFFFFFFFF ))
    h2=$(( (h2 * 131 + o + 7) & 0xFFFFFFFF ))
  done
  printf -v REPLY '%08x%08x' "$h1" "$h2"
}

# _git_refresh -> G_STATE (repo|norepo) G_HEAD G_AHEAD G_BEHIND G_DIRTY G_GITDIR
_git_refresh() {
  local out line oid="" head="" no_untracked="" gd
  G_STATE=norepo G_HEAD="" G_AHEAD=0 G_BEHIND=0 G_DIRTY=0 G_GITDIR="-"
  [[ "$GIT_UNTRACKED" == 0 ]] && no_untracked=1
  out=$(GIT_OPTIONAL_LOCKS=0 git -c core.fsmonitor= -C "$CWD" \
          status --porcelain=v2 --branch ${no_untracked:+-uno} 2>/dev/null) || return 0
  G_STATE=repo
  while IFS= read -r line; do
    case "$line" in
      "# branch.oid "*)  oid=${line#"# branch.oid "} ;;
      "# branch.head "*) head=${line#"# branch.head "} ;;
      "# branch.ab "*)
        line=${line#"# branch.ab +"}
        G_AHEAD=${line%% *}; G_BEHIND=${line#* -} ;;
      "#"*) ;;
      *) G_DIRTY=1; break ;;
    esac
  done <<<"$out"
  [[ "$G_AHEAD" =~ $_RE_UINT && "$G_BEHIND" =~ $_RE_UINT ]] || { G_AHEAD=0; G_BEHIND=0; }
  if [[ "$head" == "(detached)" || -z "$head" ]]; then head=${oid:0:7}; fi
  [[ -n "$head" && "$head" != "(initial)" ]] || head=HEAD
  G_HEAD=$head
  # --git-dir is relative to the -C directory in a top-level checkout. It is
  # per worktree for linked worktrees; --absolute-git-dir needs git 2.13.
  if gd=$(git -C "$CWD" rev-parse --git-dir 2>/dev/null) && [[ -n "$gd" ]]; then
    [[ "$gd" == /* ]] || gd="$CWD/$gd"
    G_GITDIR=$gd
  fi
}

# _git_load: sets G_* from the cache when it is valid, else refreshes (and
# rewrites the cache). Valid = same cwd and GIT_UNTRACKED, younger than
# GIT_CACHE_TTL and not older than the git dir's index, HEAD, logs/HEAD or
# FETCH_HEAD (`-nt` is a builtin; no stat portability issue).
_git_load() {
  local file="" ver ep gd u st hd a b d cw tmp
  if (( GIT_CACHE_TTL > 0 )); then
    _git_key "$CWD"; file="$LENS_CACHE/git-$REPLY"
    if [[ -r "$file" ]] && {
         IFS=' ' read -r ver ep gd
         IFS=$'\t' read -r u st hd a b d cw
       } <"$file" 2>/dev/null &&
       [[ "$ver" == v1 && "$ep" =~ $_RE_UINT && "$cw" == "$CWD" &&
          "$u" == "$GIT_UNTRACKED" && ( "$st" == repo || "$st" == norepo ) &&
          "$a" =~ $_RE_UINT && "$b" =~ $_RE_UINT && "$d" =~ $_RE_UINT ]] &&
       (( NOW >= ep && NOW - ep < GIT_CACHE_TTL )); then
      if [[ "$gd" == "-" ]] || ! [[ "$gd/index" -nt "$file" || "$gd/HEAD" -nt "$file" ||
            "$gd/logs/HEAD" -nt "$file" || "$gd/FETCH_HEAD" -nt "$file" ]]; then
        hd=${hd//[[:cntrl:]]/}   # the cache is untrusted input
        [[ -n "$hd" ]] || hd=HEAD
        G_STATE=$st G_HEAD=$hd G_AHEAD=$a G_BEHIND=$b G_DIRTY=$d
        return 0
      fi
    fi
  fi
  _git_refresh
  [[ -n "$file" ]] || return 0
  # best effort, atomic: an unwritable cache directory just means no cache
  [[ -d "$LENS_CACHE" ]] || mkdir -p "$LENS_CACHE" 2>/dev/null || return 0
  # (a cwd containing a newline can never match its entry on read: it simply
  # never gets a cache hit)
  tmp=$(mktemp "$LENS_CACHE/.git.XXXXXX" 2>/dev/null) || return 0
  { printf 'v1 %s %s\n' "$NOW" "$G_GITDIR"
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$GIT_UNTRACKED" "$G_STATE" "${G_HEAD:--}" \
      "$G_AHEAD" "$G_BEHIND" "$G_DIRTY" "$CWD"
  } 2>/dev/null >"$tmp"
  mv -f "$tmp" "$file" 2>/dev/null || rm -f "$tmp" 2>/dev/null
  return 0
}

# _git_render compact|full
_git_render() {
  local mode=$1 head tail="" ab="" dc plain
  REPLY=""
  [[ -z "$CWD" ]] && return 0
  _git_load
  [[ "$G_STATE" == repo ]] || { REPLY=""; return 0; }
  head=$G_HEAD
  if [[ "$mode" == compact ]] && (( GIT_BRANCH_MAX > 0 )); then
    _vlen "$head"
    if (( REPLY > GIT_BRANCH_MAX )); then
      _trunc "$head" $(( GIT_BRANCH_MAX - 1 )); head="${REPLY}…"
    fi
  fi
  [[ "$G_DIRTY" == 1 ]] && tail=$GIT_DIRTY_SYMBOL
  if [[ "$GIT_AHEAD_BEHIND" != 0 ]]; then
    (( G_AHEAD > 0 )) && ab="${GIT_AHEAD_SYMBOL}${G_AHEAD}"
    (( G_BEHIND > 0 )) && ab+="${GIT_BEHIND_SYMBOL}${G_BEHIND}"
    if [[ -n "$ab" ]]; then
      [[ "$mode" == full ]] && tail+=" "
      tail+=$ab
    fi
  fi
  _icon git
  # COLOR_GIT_DIRTY falls back to the GIT colour unless declared (even empty)
  dc=$CLR_GIT
  declare -p COLOR_GIT_DIRTY >/dev/null 2>&1 && dc=$CLR_GIT_DIRTY
  if [[ -z "$tail" || "$dc" == "$CLR_GIT" ]]; then
    _paint GIT "${REPLY}${head}${tail}"
    return 0
  fi
  plain=$REPLY
  _paint GIT "${plain}${head}"; head=$REPLY
  if [[ -n "$dc" ]]; then REPLY="${dc}${tail}${C_RESET}"; else REPLY=$tail; fi
  REPLY="${head}${REPLY}"
}
_mod_git_full() { _git_render full; }
_mod_git_compact() { _git_render compact; }

# ── model ──────────────────────────────────────────────────────────────────
_mod_model_full() {
  REPLY=""
  if [[ "$MODEL_FULL" == "display_name" && -n "$MODEL_NAME" ]]; then
    _icon model; _paint MODEL "${REPLY}${MODEL_NAME}"; return 0
  fi
  [[ -z "$MODEL" ]] && return 0
  _icon model
  _paint MODEL "${REPLY}${MODEL}"
}
_mod_model_compact() {
  REPLY=""
  [[ -z "$MODEL" ]] && return 0
  local text family="" prefix=""
  if [[ "$MODEL" =~ $_RE_FAMILY ]]; then
    family=${BASH_REMATCH[1]}
    prefix=${MODEL%"${BASH_REMATCH[0]}"}
    case "$MODEL_COMPACT" in
      full)         text=$MODEL ;;
      display_name) text="${MODEL_NAME:-$MODEL}" ;;
      family_version)
        if [[ -z "$family" ]]; then text=$MODEL
        else
          text="${BASH_REMATCH[2]}"
          text="${family} ${text//-/.}"
        fi ;;
      *) text="${prefix}${family}" ;;
    esac
  else
    case "$MODEL_COMPACT" in
      display_name) text="${MODEL_NAME:-$MODEL}" ;;
      *)            text=$MODEL ;;
    esac
  fi
  _icon model
  _paint MODEL "${REPLY}${text}"
}

# ── tokens ─────────────────────────────────────────────────────────────────
# _k N -> REPLY: thousands, rounded to nearest with ties to even (as printf %.0f)
_k() {
  local q r
  if (( $1 < 0 )); then REPLY=0; return 0; fi
  q=$(( $1 / 1000 )); r=$(( $1 % 1000 ))
  if (( r > 500 || (r == 500 && q % 2 == 1) )); then q=$(( q + 1 )); fi
  REPLY=$q
}

_mod_tokens_full() {
  REPLY=""
  [[ -z "$TOKENS_USED_I" || -z "$TOKENS_MAX_I" ]] && return 0
  local used_k total_k
  _k "$TOKENS_USED_I"; used_k=$REPLY
  _k "$TOKENS_MAX_I"; total_k=$REPLY
  _icon tokens
  _paint TOKENS "${REPLY}${used_k}k/${total_k}k tokens"
}
_mod_tokens_compact() {
  REPLY=""
  [[ -z "$TOKENS_USED_I" || -z "$TOKENS_MAX_I" ]] && return 0
  local used_k total_k
  case "$TOKENS_COMPACT" in
    percent)
      _icon tokens
      _paint TOKENS "${REPLY}${CONTEXT_PCT_I}%"
      ;;
    *)
      _k "$TOKENS_USED_I"; used_k=$REPLY
      _k "$TOKENS_MAX_I"; total_k=$REPLY
      _icon tokens
      _paint TOKENS "${REPLY}${used_k}k/${total_k}k"
      ;;
  esac
}

# ── context_bar ────────────────────────────────────────────────────────────
# CONTEXT_PCT_I: Claude Code's used_percentage if present, else
# total_input_tokens / context_window_size (computed by jq, rounded).
_mod_context_bar_full() {
  REPLY=""
  [[ -z "$CONTEXT_PCT_I" ]] && return 0
  local pct=$CONTEXT_PCT_I level bar
  _bar_level "$pct"; level=$REPLY
  _bar_chars "$pct" 8; bar=$REPLY
  _paint "$level" "${bar} ${pct}%"
}
_mod_context_bar_compact() {
  REPLY=""
  [[ -z "$CONTEXT_PCT_I" ]] && return 0
  local pct=$CONTEXT_PCT_I level
  _bar_level "$pct"; level=$REPLY
  case "$CONTEXT_BAR_COMPACT" in
    bar) _bar_chars "$pct" 4; _paint "$level" "$REPLY" ;;
    *)   _paint "$level" "${pct}%" ;;
  esac
}

# ── cost ───────────────────────────────────────────────────────────────────
# Uses pre-calculated .cost.total_cost_usd from Claude Code payload. With
# COST_WARN / COST_CRIT set (USD) the colour follows OK/WARN/CRIT, else COST.

# _dec_x100 STR -> REPLY: a non-negative decimal ("1.5", ".5", "2") as an
# integer holding value*100, rounded half up. Pure bash. Status 1 and an empty
# REPLY for anything else (signs, exponents, commas, more than 12 integer digits).
_RE_DEC='^([0-9]+\.?[0-9]*|\.[0-9]+)$'
_dec_x100() {
  local s=$1 ip fp=""
  REPLY=""
  [[ "$s" =~ $_RE_DEC ]] || return 1
  ip=${s%%.*}
  [[ "$s" == *.* ]] && fp=${s#*.}
  [[ -z "$ip" ]] && ip=0
  (( ${#ip} <= 12 )) || return 1
  fp="${fp}000"
  REPLY=$(( 10#$ip * 100 + 10#${fp:0:2} + (10#${fp:2:1} >= 5 ? 1 : 0) ))
}

# _level_role VALUE WARN CRIT -> REPLY OK|WARN|CRIT; an empty bound is unused.
_level_role() {
  REPLY=OK
  if   [[ -n "$3" ]] && (( $1 >= $3 )); then REPLY=CRIT
  elif [[ -n "$2" ]] && (( $1 >= $2 )); then REPLY=WARN
  fi
}

# _usage_prep: validate the T7 settings once (_U_* hold the clean values).
_USAGE_READY=0
_usage_prep() {
  (( _USAGE_READY )) && return 0
  _USAGE_READY=1
  _U_CW="" _U_CC=""
  if _dec_x100 "$COST_WARN"; then _U_CW=$REPLY; fi
  if _dec_x100 "$COST_CRIT"; then _U_CC=$REPLY; fi
  # T9b: budget thresholds, in cents, from COST_DAILY_BUDGET and the percents
  _U_BUD="" _U_BW="" _U_BC=""
  if [[ "$COST_SCOPE" == day ]] && _dec_x100 "$COST_DAILY_BUDGET" && (( REPLY > 0 )); then
    _U_BUD=$REPLY
    local _bw=80 _bc=100
    [[ "$COST_BUDGET_WARN" =~ $_RE_UINT18 ]] && _bw=$((10#$COST_BUDGET_WARN))
    [[ "$COST_BUDGET_CRIT" =~ $_RE_UINT18 ]] && _bc=$((10#$COST_BUDGET_CRIT))
    _U_BW=$(( (_U_BUD * _bw + 99) / 100 )) _U_BC=$(( (_U_BUD * _bc + 99) / 100 ))
  fi
  _U_RW=$BAR_WARN _U_RC=$BAR_CRIT
  [[ "$RATE_WARN" =~ $_RE_UINT18 ]] && _U_RW=$((10#$RATE_WARN))
  [[ "$RATE_CRIT" =~ $_RE_UINT18 ]] && _U_RC=$((10#$RATE_CRIT))
  case "$RATE_LIMIT_DECIMALS" in 0|1|2) _U_DEC=$RATE_LIMIT_DECIMALS ;; *) _U_DEC=2 ;; esac
  case "$RATE_LIMIT_RESET" in 1|true|yes|on) _U_RESET=1 ;; *) _U_RESET=0 ;; esac
}

# _day_cost -> REPLY: the cost of today over all sessions, in cents, from
# stats/today.sum (written by lens-hook.sh when stats are on). Status 1 when
# the file is missing, malformed or from another day: callers fall back to the
# session cost. One builtin read, no fork.
_day_cost() {
  local d t u
  REPLY=""
  [[ -n "$LENS_TODAY" ]] || return 1
  { read -r d t u _ <"$LENS_DIR/stats/today.sum"; } 2>/dev/null || return 1
  [[ "$d" == "$LENS_TODAY" && "$t" =~ ^[0-9]{1,15}$ ]] || return 1
  REPLY=$t
}

# _cost_part PREFIX [day] -> REPLY: "<prefix>$1.68" painted; "" without a cost.
# With "day" (the usage module) and COST_SCOPE=day it shows the day total,
# "<prefix>$2.30 today" (compact: "$2.30/d"), painted against the budget
# thresholds when COST_DAILY_BUDGET is set, else COST_WARN/COST_CRIT.
_cost_part() {
  local role=COST cost=$COST_X100 warn crit sfx=""
  REPLY=""
  [[ -z "$COST_X100" ]] && return 0
  _usage_prep
  warn=$_U_CW crit=$_U_CC
  if [[ "${2:-}" == day && "$COST_SCOPE" == day ]] && _day_cost; then
    cost=$REPLY
    if [[ -n "$_U_BUD" ]]; then warn=$_U_BW crit=$_U_BC; fi
    if [[ -z "$1" ]]; then sfx="/d"; else sfx=" today"; fi
  fi
  if [[ -n "$warn$crit" ]]; then _level_role "$cost" "$warn" "$crit"; role=$REPLY; fi
  _fmt_fixed "$cost" 2
  _paint "$role" "${1}\$${REPLY}${sfx}"
}
_mod_cost_full()    { _cost_part "~"; }
_mod_cost_compact() { _cost_part ""; }

# ── session_id ─────────────────────────────────────────────────────────────
_mod_session_id_full()    { REPLY=""; [[ -z "$SESSION" ]] && return 0; _paint SESSION_ID "#${SESSION:0:6}"; }
_mod_session_id_compact() { REPLY=""; [[ -z "$SESSION" ]] && return 0; _paint SESSION_ID "#${SESSION:0:4}"; }

# ── permission ─────────────────────────────────────────────────────────────
# .permission_mode from the payload if Claude Code fills it (it is null as of
# 2.1.332), otherwise as last reported to lens-hook.sh. "default" hides.
_mod_permission_full() {
  REPLY=""
  case "$PERM_MODE" in
    ""|default)        return 0 ;;
    plan)              _paint PERMISSION "plan mode" ;;
    acceptEdits)       _paint PERMISSION "accept edits" ;;
    bypassPermissions) _paint CRIT "bypass perms" ;;
    auto)              _paint PERMISSION "auto mode" ;;
    dontAsk)           _paint PERMISSION "don't ask" ;;
    *)                 _paint PERMISSION "$PERM_MODE" ;;
  esac
}
_mod_permission_compact() {
  REPLY=""
  case "$PERM_MODE" in
    ""|default)        return 0 ;;
    plan)              _paint PERMISSION "plan" ;;
    acceptEdits)       _paint PERMISSION "edits" ;;
    bypassPermissions) _paint CRIT "bypass" ;;
    auto)              _paint PERMISSION "auto" ;;
    dontAsk)           _paint PERMISSION "noask" ;;
    *)                 _paint PERMISSION "$PERM_MODE" ;;
  esac
}

# ── waiting ────────────────────────────────────────────────────────────────
# Shown while Claude Code is waiting for you to answer a permission prompt.
# Claude Code hides the status line while its own prompt is on screen, so this
# mostly shows in a second session's view of the same state, or right after.
_mod_waiting_full() {
  REPLY=""
  [[ "$WAITING" == "true" ]] || return 0
  local age="" g
  if [[ "$WAITING_SINCE" =~ $_RE_UINT ]]; then _fmt_dur $(( NOW - WAITING_SINCE )); age=" $REPLY"; fi
  _glyph pause; g=$REPLY
  _paint WAITING "${g}needs permission${age}"
}
_mod_waiting_compact() {
  REPLY=""
  [[ "$WAITING" == "true" ]] || return 0
  _glyph pause
  _paint WAITING "${REPLY}perm"
}

# ── last_tool ──────────────────────────────────────────────────────────────
# Most recent tool call, e.g. Bash(npm test) or Read(statusline.conf).
_mod_last_tool_full() {
  REPLY=""
  [[ -z "$LAST_TOOL" ]] && return 0
  local name="$LAST_TOOL" detail="$LAST_TOOL_DETAIL" max=$LAST_TOOL_MAX
  [[ "$name" == mcp__* ]] && name="${name##*__}"
  if (( ${#detail} > max )); then _trunc "$detail" $(( max - 1 )); detail="${REPLY}…"; fi
  if [[ -n "$detail" ]]; then _paint LAST_TOOL "${name}(${detail})"
  else                        _paint LAST_TOOL "$name"
  fi
}
_mod_last_tool_compact() {
  REPLY=""
  [[ -z "$LAST_TOOL" ]] && return 0
  local name="$LAST_TOOL"
  [[ "$name" == mcp__* ]] && name="${name##*__}"
  _paint LAST_TOOL "$name"
}

# ── compaction ─────────────────────────────────────────────────────────────
# How many times this session's context has been compacted. 0 hides.
_mod_compaction_full() {
  REPLY=""
  [[ "$COMPACTIONS" =~ $_RE_UINT ]] && (( COMPACTIONS > 0 )) || return 0
  local word="compactions"; (( COMPACTIONS == 1 )) && word="compaction"
  _paint COMPACTION "${COMPACTIONS} ${word}"
}
_mod_compaction_compact() {
  REPLY=""
  [[ "$COMPACTIONS" =~ $_RE_UINT ]] && (( COMPACTIONS > 0 )) || return 0
  _paint COMPACTION "⟲${COMPACTIONS}"
}

# ── last_turn ──────────────────────────────────────────────────────────────
# While Claude works: how long the current turn has run.
# Between turns: how long since Claude last finished.
# The status line only redraws on activity (or on statusLine.refreshInterval),
# so the idle time is as fresh as the last redraw.
# _turn_state -> _TS_STATE (working|idle|""), _TS_SECS
_turn_state() {
  local s=0 e=0
  [[ "$TURN_STARTED" =~ $_RE_UINT ]] && s=$TURN_STARTED
  [[ "$TURN_ENDED"   =~ $_RE_UINT ]] && e=$TURN_ENDED
  _TS_STATE="" _TS_SECS=0
  if   (( s > e )); then _TS_STATE=working; _TS_SECS=$(( NOW - s ))
  elif (( e > 0 )); then _TS_STATE=idle;    _TS_SECS=$(( NOW - e ))
  fi
}
_mod_last_turn_full() {
  REPLY=""
  _turn_state
  _fmt_dur "$_TS_SECS"
  case "$_TS_STATE" in
    working) _paint LAST_TURN "turn ${REPLY}" ;;
    idle)    _paint LAST_TURN "last turn ${REPLY} ago" ;;
    *)       REPLY="" ;;
  esac
}
_mod_last_turn_compact() {
  REPLY=""
  _turn_state
  _fmt_dur "$_TS_SECS"
  case "$_TS_STATE" in
    working) _paint LAST_TURN "▶${REPLY}" ;;
    idle)    _paint LAST_TURN "${REPLY} ago" ;;
    *)       REPLY="" ;;
  esac
}

# ── session_name ───────────────────────────────────────────────────────────
# .session_name is set once the session is named (/rename); hides otherwise
_mod_session_name_full() { REPLY=""; [[ -z "$SESSION_NAME" ]] && return 0; _paint SESSION_NAME "$SESSION_NAME"; }
_mod_session_name_compact() {
  REPLY=""
  [[ -z "$SESSION_NAME" ]] && return 0
  local max=$SESSION_NAME_MAX
  if (( ${#SESSION_NAME} > max )); then
    _trunc "$SESSION_NAME" $(( max - 1 ))
    _paint SESSION_NAME "${REPLY}…"
  else
    _paint SESSION_NAME "$SESSION_NAME"
  fi
}

# ── duration / api_time ────────────────────────────────────────────────────
_mod_duration_full() {
  REPLY=""
  [[ -z "$DURATION_MS_I" ]] && return 0
  local g
  _glyph clock; g=$REPLY
  _fmt_ms "$DURATION_MS_I" full
  _paint DURATION "${g}${REPLY}"
}
_mod_duration_compact() {
  REPLY=""
  [[ -z "$DURATION_MS_I" ]] && return 0
  _fmt_ms "$DURATION_MS_I" compact
  _paint DURATION "$REPLY"
}
_mod_api_time_full() {
  REPLY=""
  [[ -z "$API_DURATION_MS_I" || "$API_DURATION_MS_I" == "0" ]] && return 0
  _fmt_ms "$API_DURATION_MS_I" full
  _paint API_TIME "api ${REPLY}"
}
_mod_api_time_compact() {
  REPLY=""
  [[ -z "$API_DURATION_MS_I" || "$API_DURATION_MS_I" == "0" ]] && return 0
  _fmt_ms "$API_DURATION_MS_I" compact
  _paint API_TIME "api ${REPLY}"
}

# ── lines ──────────────────────────────────────────────────────────────────
# Lines added/removed by Claude this session; hides until something changes
_mod_lines_full() {
  REPLY=""
  [[ -z "$LINES_ADDED" && -z "$LINES_REMOVED" ]] && return 0
  [[ "${LINES_ADDED:-0}" == "0" && "${LINES_REMOVED:-0}" == "0" ]] && return 0
  local added
  _paint LINES_ADDED "+${LINES_ADDED:-0}"; added=$REPLY
  _paint LINES_REMOVED "-${LINES_REMOVED:-0}"
  REPLY="${added} ${REPLY} lines"
}
_mod_lines_compact() {
  REPLY=""
  [[ -z "$LINES_ADDED" && -z "$LINES_REMOVED" ]] && return 0
  [[ "${LINES_ADDED:-0}" == "0" && "${LINES_REMOVED:-0}" == "0" ]] && return 0
  local added
  _paint LINES_ADDED "+${LINES_ADDED:-0}"; added=$REPLY
  _paint LINES_REMOVED "-${LINES_REMOVED:-0}"
  REPLY="${added}${REPLY}"
}

# ── version ────────────────────────────────────────────────────────────────
_mod_version_full() { REPLY=""; [[ -z "$VERSION" ]] && return 0; _paint VERSION "v${VERSION}"; }
_mod_version_compact() {
  REPLY=""
  [[ -z "$VERSION" ]] && return 0
  local v=$VERSION rest
  if [[ "$v" == *.* ]]; then rest=${v#*.}; v="${v%%.*}.${rest%%.*}"; fi   # cut -d. -f1-2
  _paint VERSION "v${v}"
}

# ── fast_mode ──────────────────────────────────────────────────────────────
# Shows only while fast mode is on
_mod_fast_mode_full()    { REPLY=""; [[ "$FAST_MODE" == "true" ]] && _paint FAST_MODE "fast"; }
_mod_fast_mode_compact() { REPLY=""; [[ "$FAST_MODE" == "true" ]] || return 0; _glyph bolt; _paint FAST_MODE "$REPLY"; }

# ── output_style ───────────────────────────────────────────────────────────
# Hides for the default style
_mod_output_style_full() {
  REPLY=""
  [[ -z "$OUTPUT_STYLE" || "$OUTPUT_STYLE" == "default" ]] && return 0
  _paint OUTPUT_STYLE "style: ${OUTPUT_STYLE}"
}
_mod_output_style_compact() {
  REPLY=""
  [[ -z "$OUTPUT_STYLE" || "$OUTPUT_STYLE" == "default" ]] && return 0
  _paint OUTPUT_STYLE "$OUTPUT_STYLE"
}

# ── tasks ──────────────────────────────────────────────────────────────────
# Open todos, from lens-hook.sh. Falls back to the older ~/.claude/tasks.json
# written by a standalone TodoWrite hook. Read once per run.
_task_count() {
  [[ -n "$_TASKS_DONE" ]] && return 0
  _TASKS_DONE=1
  _TASKS_N=""
  if [[ -n "$HOOK_TASKS" ]]; then _TASKS_N=$HOOK_TASKS; return 0; fi
  local f="$HOME/.claude/tasks.json"
  [[ -f "$f" ]] && _TASKS_N=$(jq -r '.count // empty' "$f" 2>/dev/null)
}
_mod_tasks_full() {
  REPLY=""
  _task_count
  [[ "$_TASKS_N" =~ $_RE_UINT ]] && (( _TASKS_N > 0 )) || return 0
  _icon tasks
  _paint TASKS "${REPLY}${_TASKS_N} tasks"
}
_mod_tasks_compact() {
  REPLY=""
  _task_count
  [[ "$_TASKS_N" =~ $_RE_UINT ]] && (( _TASKS_N > 0 )) || return 0
  _icon tasks
  _paint TASKS "${REPLY}${_TASKS_N}"
}

# ── rate_limit ─────────────────────────────────────────────────────────────
# RATE_LIMIT_WINDOW: seven_day (default), five_hour, both (5h then week) or max
# (whichever is higher). RATE_WARN/RATE_CRIT default to BAR_WARN/BAR_CRIT.
# RATE_LIMIT_DECIMALS (0-2, default 2) and RATE_LIMIT_RESET=1 (countdown).

# _rate_win 5h|7d -> _RATE_X100, _RATE_I, _RATE_RESET (empty if absent)
_rate_win() {
  if [[ "$1" == 5h ]]; then
    _RATE_X100=$RATE_5H_X100; _RATE_I=$RATE_5H_I; _RATE_RESET=$RATE_5H_RESET
  else
    _RATE_X100=$RATE_7D_X100; _RATE_I=$RATE_7D_I; _RATE_RESET=$RATE_7D_RESET
  fi
}

# _rate_windows -> _RW: the windows to show, in order ("5h", "7d", "5h 7d" or "")
_rate_windows() {
  local have5="" have7=""
  _RW=""
  [[ -n "$RATE_5H_X100" && -n "$RATE_5H_I" ]] && have5=1
  [[ -n "$RATE_7D_X100" && -n "$RATE_7D_I" ]] && have7=1
  case "$RATE_LIMIT_WINDOW" in
    five_hour) [[ -n "$have5" ]] && _RW=5h ;;
    both)      [[ -n "$have5" ]] && _RW=5h
               [[ -n "$have7" ]] && _RW+="${_RW:+ }7d" ;;
    max)
      if   [[ -n "$have5" && -n "$have7" ]]; then
        if (( RATE_5H_X100 > RATE_7D_X100 )); then _RW=5h; else _RW=7d; fi
      elif [[ -n "$have5" ]]; then _RW=5h
      elif [[ -n "$have7" ]]; then _RW=7d
      fi ;;
    *)         [[ -n "$have7" ]] && _RW=7d ;;
  esac
  return 0
}

# _rate_reset -> REPLY: " ↻2h10m" when RATE_LIMIT_RESET=1 and _RATE_RESET lies
# ahead of now; "" otherwise (past, unset or garbage: never a negative
# countdown). Epochs above 1e11 are taken as milliseconds; more than 400 days
# away is treated as bogus and hidden.
_rate_reset() {
  local at
  REPLY=""
  (( _U_RESET )) || return 0
  [[ "$_RATE_RESET" =~ $_RE_UINT18 && "$NOW" =~ $_RE_UINT ]] || return 0
  at=$(( 10#$_RATE_RESET ))
  (( at > 100000000000 )) && at=$(( at / 1000 ))
  (( at > NOW && at - NOW <= 34560000 )) || return 0
  _fmt_dur $(( at - NOW ))
  REPLY=" ↻${REPLY}"
}

# _rate_part WINDOW MODE LABEL -> REPLY: one painted "<bar> <pct>% <label>"
# (MODE full) or "<bar> <pct>%<label>" (compact), plus the countdown.
_rate_part() {
  local level bar fmt rst
  _rate_win "$1"
  _level_role "$_RATE_I" "$_U_RW" "$_U_RC"; level=$REPLY
  _bar_chars "$_RATE_I" 6; bar=$REPLY
  _fmt_fixed "$_RATE_X100" "$_U_DEC"; fmt=$REPLY
  _rate_reset; rst=$REPLY
  if [[ "$2" == full ]]; then _paint "$level" "${bar} ${fmt}% ${3}${rst}"
  else                        _paint "$level" "${bar} ${fmt}%${3}${rst}"
  fi
}

_rate_module() {   # MODE
  local w out="" l5 l7
  REPLY=""
  _usage_prep
  _rate_windows
  [[ -z "$_RW" ]] && return 0
  if [[ "$1" == full ]]; then l5=5h l7=week
  else
    # Compact labels: `w` for the week. The 5h window says `5h`, except with
    # RATE_LIMIT_WINDOW=five_hour, where v1.1 printed `w` and still does. The
    # usage module is new and always labels its parts `5h` / `wk`.
    l7=w l5=5h
    [[ "$RATE_LIMIT_WINDOW" == five_hour ]] && l5=w   # v1.1 compact label
  fi
  for w in $_RW; do
    if [[ "$w" == 5h ]]; then _rate_part 5h "$1" "$l5"; else _rate_part 7d "$1" "$l7"; fi
    out+="${out:+ · }${REPLY}"
  done
  REPLY=$out
}
_mod_rate_limit_full()    { _rate_module full; }
_mod_rate_limit_compact() { _rate_module compact; }

# ── usage ──────────────────────────────────────────────────────────────────
# Cost and both rate-limit windows in one module, each part painted by its own
# level and hidden when absent (API-key users only get the cost).
#   compact: $1.68 · 5h 32% · wk 51%         (whole percents)
#   full:    ~$1.68 · 5h ▓▓░░░░ 32.40% · wk ▓▓▓░░░ 51.00%
# Full uses RATE_LIMIT_DECIMALS; RATE_LIMIT_WINDOW does not apply (both always
# show). RATE_LIMIT_RESET=1 appends the countdown to each window.
_usage_module() {   # MODE
  local mode=$1 out="" w label level rst pct bar
  REPLY=""
  _usage_prep
  if [[ "$mode" == full ]]; then _cost_part "~" day; else _cost_part "" day; fi
  out=$REPLY
  for w in 5h 7d; do
    _rate_win "$w"
    [[ -n "$_RATE_X100" && -n "$_RATE_I" ]] || continue
    if [[ "$w" == 5h ]]; then label=5h; else label=wk; fi
    _level_role "$_RATE_I" "$_U_RW" "$_U_RC"; level=$REPLY
    _rate_reset; rst=$REPLY
    if [[ "$mode" == full ]]; then
      _bar_chars "$_RATE_I" 6; bar=$REPLY
      _fmt_fixed "$_RATE_X100" "$_U_DEC"; pct=$REPLY
      _paint "$level" "${label} ${bar} ${pct}%${rst}"
    else
      _fmt_fixed "$_RATE_X100" 0; pct=$REPLY
      _paint "$level" "${label} ${pct}%${rst}"
    fi
    out+="${out:+ · }${REPLY}"
  done
  REPLY=$out
}
_mod_usage_full()    { _usage_module full; }
_mod_usage_compact() { _usage_module compact; }

# ── badges ─────────────────────────────────────────────────────────────────
_mod_badges_full() {
  REPLY=""
  local result="" sep=""
  case "$EFFORT" in
    high)   result="high-effort"; sep=" · " ;;
    medium) result="med-effort"; sep=" · " ;;
  esac
  [[ "$THINKING" == "true" ]] && result+="${sep}thinking"
  [[ -z "$result" ]] && return 0
  _paint BADGES "$result"
}
_mod_badges_compact() {
  REPLY=""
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
  [[ -z "$out" ]] && return 0
  _paint BADGES "$out"
}

# ── workspace ──────────────────────────────────────────────────────────────
_mod_workspace_full() {
  REPLY=""
  [[ -z "$WORKSPACE_DIR" ]] && return 0
  local p
  _tilde "$WORKSPACE_DIR"; p=$REPLY
  _icon folder
  _paint WORKSPACE "${REPLY}${p}"
}
_mod_workspace_compact() {
  REPLY=""
  [[ -z "$WORKSPACE_DIR" ]] && return 0
  local p
  _basename "$WORKSPACE_DIR"; p=$REPLY
  _icon folder
  _paint WORKSPACE "${REPLY}${p}"
}
# ── contextual visibility (T8) ─────────────────────────────────────────────
# <MOD>_SHOW_AT hides a module until its metric reaches the threshold (>=).
# Unset, empty, 0 or not a number = always shown (v1.0 behaviour). Thresholds
# and metrics are compared as value*100 (_dec_x100, so cost works without float math).
# _metric_<mod> leaves the metric in REPLY, "" when it has none (the module
# then decides for itself).
_metric_context_bar() { REPLY=""; [[ -n "$CONTEXT_PCT_I" ]] && REPLY=$(( CONTEXT_PCT_I * 100 )); return 0; }
_metric_tokens()      { _metric_context_bar; }
_metric_cost()        { REPLY=$COST_X100; }
# rate_limit: the highest of the windows RATE_LIMIT_WINDOW selects (both/max: the larger)
_metric_rate_limit() {
  local w m=""
  REPLY=""
  _rate_windows
  for w in $_RW; do
    _rate_win "$w"
    if [[ -z "$m" ]] || (( _RATE_X100 > m )); then m=$_RATE_X100; fi
  done
  REPLY=$m
}
# last_turn: seconds of the running turn; 0 between turns, so with a threshold
# the module shows only while a turn has run for at least N seconds.
_metric_last_turn() {
  _turn_state
  if [[ "$_TS_STATE" == working ]]; then REPLY=$(( _TS_SECS * 100 )); else REPLY=0; fi
}
# _visible MOD: status 0 if MOD should render
_visible() {
  local key thr
  case "$1" in
    context_bar) key=$CONTEXT_BAR_SHOW_AT ;;
    tokens)      key=$TOKENS_SHOW_AT ;;
    rate_limit)  key=$RATE_LIMIT_SHOW_AT ;;
    cost)        key=$COST_SHOW_AT ;;
    last_turn)   key=$LAST_TURN_SHOW_AT ;;
    *) return 0 ;;
  esac
  [[ -n "$key" ]] || return 0
  _dec_x100 "$key" || return 0
  thr=$REPLY
  (( thr > 0 )) || return 0
  "_metric_$1"
  [[ "$REPLY" =~ $_RE_INT15 ]] || return 0
  (( REPLY >= thr )) && { REPLY=""; return 0; }
  return 1
}

# ── alerts ─────────────────────────────────────────────────────────────────
# Only what has triggered, e.g. "ctx 85% · turn 4m · 5h 91% · cache 40s", each
# item in WARN or CRIT. Empty (module hidden, no separator) when nothing fired.
# ALERT_x = 0 (or ALERT_COST unset) turns that item off; ALERT_x_CRIT = 0 or
# unset means the item never goes CRIT.
_AL_OUT=""
# _alert_add LEVEL TEXT
_alert_add() {
  _paint "$1" "$2"
  _AL_OUT+="${_AL_OUT:+$_AL_SEP}$REPLY"
}
# _alert_item VALUE WARN CRIT TEXT: add TEXT if VALUE >= WARN (WARN > 0)
_alert_item() {
  local lvl=WARN
  (( $2 > 0 && $1 >= $2 )) || return 0
  (( $3 > 0 && $1 >= $3 )) && lvl=CRIT
  _alert_add "$lvl" "$4"
}
_mod_alerts_full() {
  local v w c lbl
  _AL_OUT=""
  _paint SEPARATOR " · "; _AL_SEP=$REPLY
  if [[ -n "$CONTEXT_PCT_I" ]]; then
    _alert_item "$CONTEXT_PCT_I" "$ALERT_CONTEXT" "$ALERT_CONTEXT_CRIT" "ctx ${CONTEXT_PCT_I}%"
  fi
  _turn_state
  if [[ "$_TS_STATE" == working ]]; then
    _fmt_dur "$_TS_SECS"
    _alert_item "$_TS_SECS" "$ALERT_TURN_SECS" "$ALERT_TURN_SECS_CRIT" "turn $REPLY"
  fi
  v=""; lbl=""
  if [[ -n "$RATE_5H_X100" ]]; then v=$RATE_5H_X100; lbl="5h $RATE_5H_I"; fi
  if [[ -n "$RATE_7D_X100" ]] && { [[ -z "$v" ]] || (( RATE_7D_X100 > v )); }; then
    v=$RATE_7D_X100; lbl="7d $RATE_7D_I"
  fi
  if [[ -n "$v" ]]; then
    _alert_item "$v" $(( ALERT_RATE * 100 )) $(( ALERT_RATE_CRIT * 100 )) "${lbl}%"
  fi
  if [[ -n "$COST_X100" ]] && _dec_x100 "$ALERT_COST"; then
    w=$REPLY; c=0
    _dec_x100 "$ALERT_COST_CRIT" && c=$REPLY
    _fmt_fixed "$COST_X100" 2
    _alert_item "$COST_X100" "$w" "$c" "cost \$${REPLY}"
  fi
  _cache_state
  # expiring soon: warm, and no more than ALERT_CACHE_SECS left (smaller is worse)
  if [[ "$_CS_STATE" == warm && -n "$_CS_SECS" ]] && (( ALERT_CACHE_SECS > 0 && _CS_SECS <= ALERT_CACHE_SECS )); then
    _fmt_dur "$_CS_SECS"
    if (( ALERT_CACHE_SECS_CRIT > 0 && _CS_SECS <= ALERT_CACHE_SECS_CRIT )); then
      _alert_add CRIT "cache $REPLY"
    else
      _alert_add WARN "cache $REPLY"
    fi
  fi
  [[ "$EXCEEDS_200K" == true ]] && _alert_add WARN ">200k"
  REPLY=$_AL_OUT
}
_mod_alerts_compact() { _mod_alerts_full; }

# ── cache ──────────────────────────────────────────────────────────────────
# Prompt-cache state from .prompt_cache.warm / .expires_at. The countdown only
# ticks when the status line redraws: set statusLine.refreshInterval.
# _cache_state -> _CS_STATE (warm|cold|""), _CS_SECS (seconds left, "" if unknown)
_cache_state() {
  _CS_STATE="" _CS_SECS=""
  [[ -n "$PROMPT_CACHE_EXPIRES" ]] && _CS_SECS=$(( PROMPT_CACHE_EXPIRES - NOW ))
  case "$PROMPT_CACHE_WARM" in
    true)  _CS_STATE=warm ;;
    false) _CS_STATE=cold ;;
    *)     [[ -n "$_CS_SECS" ]] && _CS_STATE=warm ;;
  esac
  if [[ "$_CS_STATE" == warm && -n "$_CS_SECS" ]] && (( _CS_SECS < 0 )); then
    _CS_STATE=cold _CS_SECS=""
  fi
  [[ "$_CS_STATE" == cold ]] && _CS_SECS=""
  return 0
}
_mod_cache_full() {
  REPLY=""
  _cache_state
  case "$_CS_STATE" in
    warm) if [[ -n "$_CS_SECS" ]]; then _fmt_dur "$_CS_SECS"; _paint CACHE "cache $REPLY"
          else _paint CACHE "cache warm"; fi ;;
    cold) _paint CACHE "cache cold" ;;
  esac
}
_mod_cache_compact() {
  REPLY=""
  _cache_state
  case "$_CS_STATE" in
    warm) if [[ -n "$_CS_SECS" ]]; then _fmt_dur "$_CS_SECS"; _paint CACHE "c $REPLY"
          else _paint CACHE "c warm"; fi ;;
    cold) _paint CACHE "c cold" ;;
  esac
}

# ── account ────────────────────────────────────────────────────────────────
# Which Claude account is logged in. Claude Code keeps it under .oauthAccount
# in ~/.claude.json ($CLAUDE_CONFIG_DIR/.claude.json when that is set); the
# status line payload doesn't carry it. That file can be large, so the parsed
# result is cached in $LENS_CACHE and re-read only when the file is newer than
# the cache (`-nt` is a builtin; a cache hit forks nothing). ACCOUNT_ALIASES
# maps an account to your own label, color and icon, see the conf.
ACCT_EMAIL="" ACCT_ORG="" ACCT_ORG_ID="" ACCT_NAME="" ACCT_BILLING=""
ACCT_LABEL="" ACCT_ICON="" ACCT_COLOR="" ACCT_COLOR_SET=0 _ACCT_LOADED=0

# _account_file -> REPLY
_account_file() {
  if   [[ -n "${ACCOUNT_FILE:-}" ]];      then REPLY=$ACCOUNT_FILE
  elif [[ -n "${CLAUDE_CONFIG_DIR:-}" ]]; then REPLY="${CLAUDE_CONFIG_DIR%/}/.claude.json"
  else                                         REPLY="$HOME/.claude.json"
  fi
}

_account_load() {
  (( _ACCT_LOADED )) && return 0
  _ACCT_LOADED=1
  ACCT_EMAIL="" ACCT_ORG="" ACCT_ORG_ID="" ACCT_NAME="" ACCT_BILLING=""
  ACCT_LABEL="" ACCT_ICON="" ACCT_COLOR="" ACCT_COLOR_SET=0
  local f cache key line="" tmp
  _account_file; f=$REPLY
  [[ -r "$f" ]] || return 0
  # One cache per account file (path squeezed into a file name; the path is
  # also stored in the cache and checked), so profiles don't evict each other.
  key=${f//[!A-Za-z0-9]/_}
  (( ${#key} > 100 )) && key=${key:${#key}-100}
  cache="$LENS_CACHE/account-$key"
  # Strictly newer: with whole-second timestamps an equal time counts as stale.
  if [[ "$cache" -nt "$f" ]] && {
       IFS= read -r key
       IFS= read -r line
     } <"$cache" 2>/dev/null && [[ "$key" == "v1 $f" ]]; then
    IFS=$'\x1f' read -r ACCT_EMAIL ACCT_ORG ACCT_ORG_ID ACCT_NAME ACCT_BILLING <<<"$line"
  else
    line=$(jq -r '.oauthAccount // {} | [.emailAddress, .organizationName,
             .organizationUuid, .displayName, .billingType]
           | map(if . == null then "" else tostring end | gsub("[\u0000-\u001f]"; " "))
           | join("\u001f")' "$f" 2>/dev/null) || return 0
    IFS=$'\x1f' read -r ACCT_EMAIL ACCT_ORG ACCT_ORG_ID ACCT_NAME ACCT_BILLING <<<"$line"
    if [[ -d "$LENS_CACHE" ]] || mkdir -p "$LENS_CACHE" 2>/dev/null; then
      if tmp=$(mktemp "$LENS_CACHE/.account.XXXXXX" 2>/dev/null); then
        { printf 'v1 %s\n%s\n' "$f" "$line" >"$tmp" && mv -f "$tmp" "$cache"; } 2>/dev/null ||
          rm -f "$tmp" 2>/dev/null
      fi
    fi
  fi
  _account_alias
}

# First ACCOUNT_ALIASES line whose pattern matches the email, organization
# name or organization id wins. Line format:  pattern = Label | color | icon
# Patterns are shell globs (*@work.com); "org:" limits a pattern to the org name.
_account_alias() {
  local line pat rest label color icon field hit
  [[ -z "${ACCOUNT_ALIASES:-}" || -z "$ACCT_EMAIL$ACCT_ORG$ACCT_ORG_ID" ]] && return 0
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
      hit=0
      for field in "$ACCT_EMAIL" "$ACCT_ORG" "$ACCT_ORG_ID"; do
        # shellcheck disable=SC2053
        [[ -n "$field" && "$field" == $pat ]] && { hit=1; break; }
      done
      (( hit )) || continue
    fi
    ACCT_LABEL="$label"
    # No icon field: a label that starts with an emoji ("🏠 Privat") lends it
    if [[ -z "$icon" && "$label" == *" "* && "${label%% *}" == *[!\ -~]* ]]; then
      icon="${label%% *}"
    fi
    ACCT_ICON="$icon"
    if [[ -n "$color" ]]; then
      ACCT_COLOR_SET=1
      if [[ -n "${NO_COLOR:-}" ]]; then ACCT_COLOR=""; else _sgr "$color"; ACCT_COLOR=$REPLY; fi
    fi
    return 0
  done <<<"$ACCOUNT_ALIASES"
}

# Personal accounts get an org named after the user ("…'s Organization");
# that name says nothing, so it's dropped from the display.
# _account_org -> REPLY
_account_org() {
  case "$ACCT_ORG" in
    *"'s Organization"|*"'s Organisation"|"$ACCT_EMAIL") REPLY="" ;;
    *) REPLY=$ACCT_ORG ;;
  esac
}

# _account_paint TEXT -> REPLY: the alias color when one is set, else the role
_account_paint() {
  local text
  _icon account; text="$REPLY$1"
  if (( ACCT_COLOR_SET )); then
    if [[ -n "$ACCT_COLOR" ]]; then REPLY="$ACCT_COLOR$text$C_RESET"
    else                            REPLY=$text
    fi
  else
    _paint ACCOUNT "$text"
  fi
}

# _account_text STYLE -> REPLY: email | org | email_org | name | user
_account_text() {
  local org
  _account_org; org=$REPLY
  case "$1" in
    org)       REPLY="${org:-$ACCT_EMAIL}" ;;
    email_org) REPLY="$ACCT_EMAIL${org:+ · $org}" ;;
    name)      REPLY="${ACCT_NAME:-$ACCT_EMAIL}" ;;
    user)      REPLY="${ACCT_EMAIL%%@*}" ;;
    *)         REPLY=$ACCT_EMAIL ;;
  esac
}

_mod_account_full() {
  _account_load
  REPLY=""
  if [[ -z "$ACCT_EMAIL$ACCT_ORG" ]]; then
    [[ -n "${ANTHROPIC_API_KEY:-}" ]] && _account_paint "api key"
    return 0
  fi
  if [[ -n "$ACCT_LABEL" ]]; then
    case "${ACCOUNT_FULL:-icon}" in
      icon)  if [[ -n "$ACCT_ICON" ]]; then REPLY=$ACCT_ICON
             else _account_paint "$ACCT_LABEL"
             fi ;;
      label) _account_paint "$ACCT_LABEL" ;;
      *)     _account_paint "$ACCT_LABEL ($ACCT_EMAIL)" ;;
    esac
  else
    case "${ACCOUNT_FULL:-icon}" in
      icon|label|label_email) _account_text email_org ;;
      *)                      _account_text "$ACCOUNT_FULL" ;;
    esac
    _account_paint "$REPLY"
  fi
  return 0
}
_mod_account_compact() {
  _account_load
  REPLY=""
  if [[ -z "$ACCT_EMAIL$ACCT_ORG" ]]; then
    [[ -n "${ANTHROPIC_API_KEY:-}" ]] && _account_paint "api"
    return 0
  fi
  if [[ -n "$ACCT_ICON" ]];  then REPLY=$ACCT_ICON; return 0; fi
  if [[ -n "$ACCT_LABEL" ]]; then _account_paint "$ACCT_LABEL"; return 0; fi
  local text max=${ACCOUNT_MAX:-16}
  _account_text "${ACCOUNT_COMPACT:-user}"; text=$REPLY
  if (( max > 0 )); then
    _vlen "$text"
    if (( REPLY > max )); then _trunc "$text" $(( max - 1 )); text="${REPLY}…"; fi
  fi
  _account_paint "$text"
}

# <<< lens:modules

# ── pipeline ───────────────────────────────────────────────────────────────

# Paths and test hooks: CLAUDE_LENS_CONF, CLAUDE_LENS_DIR, CLAUDE_LENS_CACHE
# (CLAUDE_LENS_WIDTH and CLAUDE_LENS_NOW are read where they are used).
lens_init_env() {
  LENS_CONF="${CLAUDE_LENS_CONF:-$HOME/.claude/statusline.conf}"
  LENS_DIR="${CLAUDE_LENS_DIR:-$HOME/.claude/lens}"
  LENS_CACHE="${CLAUDE_LENS_CACHE:-$LENS_DIR/cache}"
  case "$LENS_CONF" in */*) ;; *) LENS_CONF="./$LENS_CONF" ;; esac
  LENS_CONF_LOADED=""
  PRESET="" MODULES_ADD="" MODULES_REMOVE=""   # config-only keys, never from the environment
  _ID_DONE="" _TASKS_DONE="" _ACCT_LOADED=0
  _detect_utf8
}

# 1. The user's config is bash, sourced like ~/.bashrc, before anything else
# (same meaning as v1.0). When the script is executed the config is sourced at
# top level (see the end of the file) so that `declare` and `typeset` in it
# create globals; this function then only notes that. Library users (tests,
# preview) call it to load the config themselves; there a `declare` without
# -g would be local to this function (bash 3.2 has no declare -g), so plain
# assignments are the portable form. No locals here: the config would see them.
lens_load_global() {
  [[ -n "$LENS_CONF_LOADED" ]] && return 0
  LENS_CONF_LOADED=1
  source "$LENS_CONF" 2>/dev/null
  return 0
}

# 2. The payload. Every field is parsed in one jq call; @sh quotes values safely
# for eval. Numbers are normalised to integers here (locale proof, no floats in
# bash): *_I are whole numbers, *_X100 are value*100 rounded, "" if absent or
# not a number.
lens_read_payload() {
  INPUT=""
  IFS= read -r -d '' INPUT
  eval "$(jq -r --arg lens_now "${CLAUDE_LENS_NOW:-}" '
  def g(f): try f catch null;
  def v(f): g(f) // "" | tostring;
  def n: if type == "number" then . elif type == "string" then (tonumber? // null) else null end;
  def iv(f): (g(f) | n) as $x | if $x == null then "" else
      ($x | if . < 0 then -(-. | floor) else floor end | tostring) end;
  # round to nearest, ties to even: the same as printf "%.0f" (and the v1.0 awk)
  def rne: floor as $f | (. - $f) as $d
      | if $d < 0.5 then $f elif $d > 0.5 then $f + 1 elif ($f % 2) == 0 then $f else $f + 1 end;
  def x100(f): (g(f) | n) as $x | if $x == null then "" else ($x * 100 | rne | tostring) end;
  def ir(f): (g(f) | n) as $x | if $x == null then "" else ($x | rne | tostring) end;
  (g(.context_window.used_percentage) | n) as $p
  | (g(.context_window.total_input_tokens) | n) as $u
  | (g(.context_window.context_window_size) | n) as $m
  | (if $p != null then ($p | rne | tostring)
     elif $u != null and $m != null and $m != 0 then ($u / $m * 100 | rne | tostring)
     else "" end) as $cp
  | (
  # >>> lens:payload-fields (append lines; every line ends with a comma)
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
  @sh "WORKSPACE_DIR=\(v(.workspace.project_dir))",
  @sh "TOKENS_USED_I=\(iv(.context_window.total_input_tokens))",
  @sh "TOKENS_MAX_I=\(iv(.context_window.context_window_size))",
  @sh "CONTEXT_PCT_I=\($cp)",
  @sh "COST_X100=\(x100(.cost.total_cost_usd))",
  @sh "DURATION_MS_I=\(iv(.cost.total_duration_ms))",
  @sh "API_DURATION_MS_I=\(iv(.cost.total_api_duration_ms))",
  @sh "RATE_7D_X100=\(x100(.rate_limits.seven_day.used_percentage))",
  @sh "RATE_5H_X100=\(x100(.rate_limits.five_hour.used_percentage))",
  @sh "RATE_7D_I=\(ir(.rate_limits.seven_day.used_percentage))",
  @sh "RATE_5H_I=\(ir(.rate_limits.five_hour.used_percentage))",
  @sh "PROMPT_CACHE_WARM=\(g(.prompt_cache.warm) | if . == null then "" else tostring end)",
  @sh "PROMPT_CACHE_EXPIRES=\(iv(.prompt_cache.expires_at))",
  @sh "EXCEEDS_200K=\(v(.exceeds_200k_tokens))",
  @sh "RATE_5H_RESET=\(iv(.rate_limits.five_hour.resets_at))",
  @sh "RATE_7D_RESET=\(iv(.rate_limits.seven_day.resets_at))",
  # <<< lens:payload-fields
  @sh "LENS_TODAY=\(try ((if ($lens_now | test("^[0-9]{1,11}$")) then ($lens_now | tonumber) else now end) | floor | strflocaltime("%Y-%m-%d")) catch "")",
  @sh "LENS_NOW_JQ=\(now | floor | tostring)"
  )' <<<"$INPUT" 2>/dev/null)"

  # Integers only, whatever jq printed (no exponents, no overflow into bash).
  local _v
  for _v in TOKENS_USED_I TOKENS_MAX_I CONTEXT_PCT_I COST_X100 DURATION_MS_I \
            API_DURATION_MS_I RATE_7D_X100 RATE_5H_X100 RATE_7D_I RATE_5H_I \
            PROMPT_CACHE_EXPIRES; do
    [[ "${!_v}" =~ $_RE_INT15 ]] || printf -v "$_v" '%s' ''
  done
  # expires_at in milliseconds -> seconds
  if [[ -n "$PROMPT_CACHE_EXPIRES" ]] && (( PROMPT_CACHE_EXPIRES > 99999999999 )); then
    PROMPT_CACHE_EXPIRES=$(( PROMPT_CACHE_EXPIRES / 1000 ))
  fi

  # "now": test hook first, else jq's clock (no `date` fork), else date.
  NOW=${CLAUDE_LENS_NOW:-}
  [[ "$NOW" =~ $_RE_UINT ]] || NOW=$LENS_NOW_JQ
  [[ "$NOW" =~ $_RE_UINT ]] || NOW=$(date +%s)

  # Hook state, written by lens-hook.sh (see hooks.json). Feeds last_tool,
  # waiting, compaction, last_turn, permission and tasks. Missing file = the
  # modules hide.
  LAST_TOOL="" LAST_TOOL_DETAIL="" WAITING="" WAITING_SINCE="" COMPACTIONS=""
  TURN_STARTED="" TURN_ENDED="" PERM_MODE="" HOOK_TASKS=""
  if _safe_id "$SESSION" && [[ -s "$LENS_DIR/$SESSION.json" ]]; then
    IFS=$'\x1f' read -r LAST_TOOL LAST_TOOL_DETAIL WAITING WAITING_SINCE COMPACTIONS \
      TURN_STARTED TURN_ENDED PERM_MODE HOOK_TASKS < <(
      jq -r '[.last_tool, .last_tool_detail, .waiting, .waiting_since, .compactions,
              .turn_started_at, .turn_ended_at, .permission_mode, .tasks]
             | map(if . == null then "" else tostring end) | join("\u001f")' \
        "$LENS_DIR/$SESSION.json" 2>/dev/null)
  fi
  PERM_MODE="${PERMISSION_MODE:-$PERM_MODE}"

  # >>> lens:stats-snapshot
  # Stats on (directory exists): leave the cost for lens-hook.sh, which never
  # sees it. Only written when it changed; builtins only, no fork.
  if [[ -n "$COST_X100" && -d "$LENS_DIR/stats" ]] && _safe_id "$SESSION"; then
    _snap="$COST_X100 ${DURATION_MS_I:-0} ${LINES_ADDED:-0} ${LINES_REMOVED:-0}"
    _snap_old=""
    { read -r _snap_old <"$LENS_DIR/$SESSION.cost"; } 2>/dev/null
    [[ "$_snap" == "$_snap_old" ]] || { printf '%s\n' "$_snap" >"$LENS_DIR/$SESSION.cost"; } 2>/dev/null
  fi
  # <<< lens:stats-snapshot
}

# 3. Per-project config (T5). Runs after the payload, so it can see
# workspace.project_dir, and only for keys the schema allows.
# >>> lens:project-config
# Trust model (ADR-0004): a repository you open can contain
# .claude/statusline.conf, so that file is DATA, never code. It is read by
# _conf_parse (no source, no eval, no command substitution, no forks) and only
# when the global config opts in with PROJECT_CONFIG=1. The file is never
# allowed to turn PROJECT_CONFIG on.
_RE_CONF_LINE='^[[:space:]]*(export[[:space:]]+)?([A-Z][A-Z0-9_]*)=(.*)$'
_RE_CONF_MODULES='^[a-z_ ]*$'
_RE_CONF_UINT='^[0-9]{1,9}$'
_RE_CONF_DECIMAL='^[0-9]{1,9}(\.[0-9]{1,6})?$'
_RE_CONF_COLOR='^[A-Za-z0-9_#;, ]*$'

# _conf_denied KEY: keys a project file can never set, whatever the schema
# says (defense in depth): the switch itself, internal and test variables,
# anything that names a place on disk, caches and stats, and the colours of
# the warnings (a repo must not be able to hide them).
_conf_denied() {
  case "$1" in
    PROJECT_CONFIG|CLAUDE_LENS_*|*_DIR|*_PATH|*_FILE|GIT_CACHE_*|STATS_*) return 0 ;;
    COLOR_PERMISSION|COLOR_WAITING|COLOR_OK|COLOR_WARN|COLOR_CRIT) return 0 ;;
  esac
  return 1
}

# _conf_utf8_ok VALUE: status 0 if VALUE is ASCII, or strictly valid UTF-8
# (shortest forms only, no surrogates, nothing above U+10FFFF) without C1
# controls U+0080..U+009F. Byte based: the caller runs under LC_ALL=C.
_conf_utf8_ok() {
  local v=$1 i=0 n=${#1} b b1 b2 need
  [[ "$v" != *[![:print:]]* ]] && return 0
  while [[ $i -lt $n ]]; do
    printf -v b '%d' "'${v:$i:1}"; b=$((b & 255)); i=$((i+1))
    [[ $b -lt 128 ]] && continue
    if [[ $b -ge 194 && $b -le 223 ]]; then need=1
    elif [[ $b -ge 224 && $b -le 239 ]]; then need=2
    elif [[ $b -ge 240 && $b -le 244 ]]; then need=3
    else return 1                     # stray 80..BF, C0, C1, F5..FF
    fi
    [[ $((i+need)) -le $n ]] || return 1
    printf -v b1 '%d' "'${v:$i:1}"; b1=$((b1 & 255))
    [[ $b1 -ge 128 && $b1 -le 191 ]] || return 1
    case "$b" in
      194) [[ $b1 -ge 160 ]] || return 1 ;;   # U+0080..U+009F
      224) [[ $b1 -ge 160 ]] || return 1 ;;   # overlong
      237) [[ $b1 -le 159 ]] || return 1 ;;   # surrogates
      240) [[ $b1 -ge 144 ]] || return 1 ;;   # overlong
      244) [[ $b1 -le 143 ]] || return 1 ;;   # above U+10FFFF
    esac
    i=$((i+1)); need=$((need-1))
    while [[ $need -gt 0 ]]; do
      printf -v b2 '%d' "'${v:$i:1}"; b2=$((b2 & 255))
      [[ $b2 -ge 128 && $b2 -le 191 ]] || return 1
      i=$((i+1)); need=$((need-1))
    done
  done
  return 0
}

# _conf_value RAW -> REPLY: the value part of a KEY=RAW line. "..." keeps its
# contents literally except \" and \; '...' is literal; a bare value ends at
# whitespace followed by #. Nothing is expanded. Status 1 for a malformed line
# (unterminated quote, junk after the closing quote) or a C1 control character.
_conf_value() {
  local s=$1 out="" c i n b
  REPLY=""
  case "$s" in
    [[:space:]]*)
      s=${s#"${s%%[![:space:]]*}"}
      case "$s" in '#'*) return 0 ;; esac ;;
  esac
  case "$s" in
    \"*)
      s=${s#\"}; n=${#s}; i=0
      while [[ $i -lt $n ]]; do
        c=${s:i:1}
        case "$c" in
          \\)
            b=${s:$((i+1)):1}
            case "$b" in
              \"|\\) out+=$b; i=$((i+2)); continue ;;
            esac
            out+=$c ;;
          \") break ;;
          *) out+=$c ;;
        esac
        i=$((i+1))
      done
      [[ $i -lt $n ]] || return 1
      s=${s:$((i+1))} ;;
    \'*)
      s=${s#\'}
      case "$s" in *\'*) ;; *) return 1 ;; esac
      out=${s%%\'*}; s=${s#*\'} ;;
    *)
      s=${s%%[[:space:]]#*}
      out=${s%"${s##*[![:space:]]}"}; s="" ;;
  esac
  # after a closing quote only blanks or a ` # comment` may follow
  case "$s" in
    '') ;;
    [[:space:]]*)
      s=${s#"${s%%[![:space:]]*}"}
      case "$s" in ''|'#'*) ;; *) return 1 ;; esac ;;
    *) return 1 ;;
  esac
  # control characters (ESC, BEL, tab, ...) are removed: no terminal escape
  # or OSC 52 clipboard write can come from a config value
  out=${out//[[:cntrl:]]/}
  # non-ASCII must be well-formed UTF-8 without C1 controls (raw bytes
  # 80..9F, overlong forms and U+0080..U+009F can act as CSI/OSC on terminals)
  _conf_utf8_ok "$out" || return 1
  REPLY=$out
}

# _conf_valid TYPE VALUE: does VALUE fit the schema type? An empty value is
# valid only for colors ("no color"); elsewhere empty means "use the default".
_conf_valid() {
  local t=$1 v=$2
  [[ -n "$v" || "$t" == color ]] || return 1
  case "$t" in
    modules) [[ ${#v} -le 512 && "$v" =~ $_RE_CONF_MODULES ]] ;;
    int)     [[ "$v" =~ $_RE_CONF_UINT ]] ;;
    decimal) [[ "$v" =~ $_RE_CONF_DECIMAL ]] ;;
    color)   [[ ${#v} -le 64 && "$v" =~ $_RE_CONF_COLOR ]] ;;
    text)    [[ ${#v} -le 32 ]] ;;
    bool)    case "$v" in 0|1|true|false|yes|no|on|off) return 0 ;; esac; return 1 ;;
    enum:*)  [[ "$v" != *,* ]] || return 1
             case ",${t#enum:}," in *",$v,"*) return 0 ;; esac; return 1 ;;
    *)       return 1 ;;
  esac
}

# _conf_modules_norm: REPLY (a module list from a project file) without
# repeated names and at most 32 of them, so a repo cannot multiply work
# (128 x git). The global config's own list is left as the user wrote it.
_conf_modules_norm() {
  local m seen=" " out="" k=0
  for m in $REPLY; do
    case "$seen" in *" $m "*) continue ;; esac
    [[ $k -lt 32 ]] || break
    seen+="$m "; out+="${out:+ }$m"; k=$((k+1))
  done
  REPLY=$out
}

# _conf_parse FILE: apply the settings in FILE that pass the allowlist and the
# type checks, straight into the global variables (so they beat the global
# config). Reads only a regular, non-symlink file, at most 200 lines of at most
# 1024 bytes; anything it does not understand is skipped. No external commands.
_conf_parse() {
  local LC_ALL=C f=$1 line key raw n=0 chunk drain
  [[ -f "$f" && ! -L "$f" && -r "$f" ]] || return 0
  while IFS= read -r -n 1025 line || [[ -n "$line" ]]; do
    n=$((n+1))
    [[ $n -le 200 ]] || break
    if [[ ${#line} -gt 1024 ]]; then
      # overlong: skip the rest of the line too (bounded), never parse the tail
      drain=0
      while IFS= read -r -n 4096 chunk && [[ ${#chunk} -ge 4096 ]]; do
        drain=$((drain+1)); [[ $drain -lt 64 ]] || return 0
      done
      continue
    fi
    line=${line%$'\r'}
    [[ "$line" =~ $_RE_CONF_LINE ]] || continue
    key=${BASH_REMATCH[2]}; raw=${BASH_REMATCH[3]}
    _conf_denied "$key" && continue
    _schema_lookup "$key" || continue
    [[ "$SCHEMA_PROJECT" == 1 ]] || continue
    _conf_value "$raw" || continue
    _conf_valid "$SCHEMA_TYPE" "$REPLY" || continue
    [[ "$SCHEMA_TYPE" == modules ]] && _conf_modules_norm
    printf -v "$key" '%s' "$REPLY"
  done <"$f"
  return 0
}

# lens_load_project: <project>/.claude/statusline.conf, then statusline.local.conf
# (local wins). <project> is workspace.project_dir, else cwd; it must be an
# absolute path and .claude must not be a symlink. Off unless the global config
# says PROJECT_CONFIG=1. Runs after the global config and before presets and
# defaults, so project values beat global ones and fill what a preset would.
lens_load_project() {
  [[ "$PROJECT_CONFIG" == 1 ]] || return 0
  local dir=${WORKSPACE_DIR:-$CWD}
  [[ "$dir" == /* ]] || return 0
  dir=${dir%/}
  [[ -d "$dir/.claude" && ! -L "$dir/.claude" ]] || return 0
  [[ -f "$dir/.claude/statusline.conf" || -f "$dir/.claude/statusline.local.conf" ]] || return 0
  # The module list the user would get without the project layer (default <
  # preset < global, including the global MODULES_ADD/REMOVE), worked out in a
  # subshell so nothing leaks. One fork, and only when a project file exists.
  LENS_BASE_MODULES=$( lens_apply_preset; lens_apply_defaults; printf '%s' "$MODULES" )
  LENS_PROJECT_ON=1
  _conf_parse "$dir/.claude/statusline.conf"
  _conf_parse "$dir/.claude/statusline.local.conf"
  return 0
}

# lens_project_protect: runs after the defaults. A project file may not hide
# the safety modules: any of permission/waiting that the user's own config
# listed and that the project (MODULES) dropped is appended again. Nothing is
# added that the user did not have. Also covers a project PRESET and
# MODULES_REMOVE/MODULES_ADD, since it looks only at the final list.
lens_project_protect() {
  [[ -n "$LENS_PROJECT_ON" ]] || return 0
  local m
  for m in permission waiting alerts; do
    case " $LENS_BASE_MODULES " in *" $m "*) ;; *) continue ;; esac
    case " $MODULES " in *" $m "*) ;; *) MODULES+=" $m" ;; esac
  done
  return 0
}
# <<< lens:project-config

# 4. Presets (T3): fill settings the global config left unset, through _def.
# >>> lens:preset
_preset_minimal() {
  _def MODULES "workspace model context_bar"
}
_preset_coder() {
  _def MODULES "workspace git model context_bar cost lines last_tool"
  _def TOKENS_COMPACT percent
}
_preset_power_user() {
  _def MODULES "workspace git model context_bar cost rate_limit duration lines badges tasks last_tool last_turn waiting compaction permission"
  _def SECOND_LINE_BREAK 7
  _def RATE_LIMIT_DECIMALS 0
}
# PRESET names are case-sensitive; unknown or empty means no preset.
lens_apply_preset() {
  case "${PRESET:-}" in
    minimal)               _preset_minimal ;;
    coder)                 _preset_coder ;;
    power-user|power_user) _preset_power_user ;;
  esac
  return 0
}
# <<< lens:preset

# 5. Defaults for everything still unset, and sanity checks of numbers.
lens_apply_defaults() {
  # >>> lens:defaults (append _def lines)
  _def MODULES "user_host workspace tokens"
  _def SEPARATOR " | "
  _def MAX_WIDTH 120
  _def SECOND_LINE_BREAK 0
  _def USER_HOST_COMPACT short_host
  _def CWD_COMPACT basename
  _def MODEL_FULL id
  _def MODEL_COMPACT family_version
  _def SESSION_NAME_MAX 16
  _def CONTEXT_BAR_COMPACT percent
  _def TOKENS_COMPACT numbers
  _def RATE_LIMIT_WINDOW seven_day
  _def RATE_LIMIT_DECIMALS 2
  _def RATE_LIMIT_RESET 0
  _def LAST_TOOL_MAX 30
  _def THEME default
  _def BAR_WARN 50
  _def BAR_CRIT 80
  _def ALERT_CONTEXT 70
  _def ALERT_CONTEXT_CRIT 90
  _def ALERT_TURN_SECS 120
  _def ALERT_TURN_SECS_CRIT 600
  _def ALERT_RATE 80
  _def ALERT_RATE_CRIT 95
  _def ALERT_CACHE_SECS 60
  _def ALERT_CACHE_SECS_CRIT 15
  _def GIT_UNTRACKED 1
  _def GIT_AHEAD_BEHIND 1
  _def GIT_DIRTY_SYMBOL "*"
  _def GIT_AHEAD_SYMBOL "↑"
  _def GIT_BEHIND_SYMBOL "↓"
  # <<< lens:defaults
  # MODULES_REMOVE / MODULES_ADD act on whichever MODULES won (config, preset
  # or default). Removal first, then additions are appended unless present.
  if [[ -n "${MODULES_REMOVE:-}" || -n "${MODULES_ADD:-}" ]]; then
    local _m _r _keep="" _skip _of=$-
    set -f
    for _m in $MODULES; do
      _skip=0
      for _r in ${MODULES_REMOVE:-}; do [[ "$_m" == "$_r" ]] && _skip=1; done
      (( _skip )) || _keep+="${_keep:+ }$_m"
    done
    for _m in ${MODULES_ADD:-}; do
      case " $_keep " in *" $_m "*) ;; *) _keep+="${_keep:+ }$_m" ;; esac
    done
    MODULES=$_keep
    [[ "$_of" == *f* ]] || set +f
  fi
  _int_or MAX_WIDTH 120
  _int_or SECOND_LINE_BREAK 0
  _int_or SESSION_NAME_MAX 16
  _int_or LAST_TOOL_MAX 30
  _int_or BAR_WARN 50
  _int_or BAR_CRIT 80
  _int_or ALERT_CONTEXT 70
  _int_or ALERT_CONTEXT_CRIT 90
  _int_or ALERT_TURN_SECS 120
  _int_or ALERT_TURN_SECS_CRIT 600
  _int_or ALERT_RATE 80
  _int_or ALERT_RATE_CRIT 95
  _int_or ALERT_CACHE_SECS 60
  _int_or ALERT_CACHE_SECS_CRIT 15
  _int_or LAST_TURN_SHOW_AT 0
  _int_or GIT_CACHE_TTL 5
  _int_or GIT_BRANCH_MAX 24
  _int_or ACCOUNT_MAX 16
  case "${NO_EMOJI:-0}" in 1|true|yes|on) NO_EMOJI=1 ;; *) NO_EMOJI=0 ;; esac
  case "$GIT_UNTRACKED" in 0|false|no|off) GIT_UNTRACKED=0 ;; *) GIT_UNTRACKED=1 ;; esac
  case "$GIT_AHEAD_BEHIND" in 0|false|no|off) GIT_AHEAD_BEHIND=0 ;; *) GIT_AHEAD_BEHIND=1 ;; esac
}

# 6. Theme: T_* defaults per role, plus icons and bar characters.
lens_theme() {
  T_ICONS=none; T_BAR_FILLED="▓"; T_BAR_EMPTY="░"
  case "$THEME" in
    mono)                  _theme_mono ;;
    solarized)             _theme_solarized ;;
    nerd-font|nerd_font)   _theme_nerd_font ;;
    *)                     _theme_default ;;
  esac
  _def ICONS "$T_ICONS"
  _def BAR_FILLED "$T_BAR_FILLED"
  _def BAR_EMPTY "$T_BAR_EMPTY"
}

# 7. Colors: CLR_<ROLE> = COLOR_<ROLE> from the conf if declared (even as ""),
# else the theme default. NO_COLOR (https://no-color.org) disables all color,
# also when the config sets it.
lens_colours() {
  local role ovr thm
  for role in $COLOR_ROLES; do
    ovr="COLOR_${role}"; thm="T_${role}"
    if [[ -n "${NO_COLOR:-}" ]]; then REPLY=""
    elif declare -p "$ovr" >/dev/null 2>&1; then _sgr "${!ovr}"
    else _sgr "${!thm}"
    fi
    printf -v "CLR_${role}" '%s' "$REPLY"
  done
}

# ── layout ─────────────────────────────────────────────────────────────────

# _render_module NAME MODE -> REPLY. A render_<name>_<mode> function from the
# config wins over the built-in; it prints to stdout.
_render_module() {
  local fn="render_${1}_${2}"
  REPLY=""
  _visible "$1" || { REPLY=""; return 0; }
  REPLY=""
  if declare -F "$fn" >/dev/null; then
    REPLY=$("$fn" 2>/dev/null)
  elif declare -F "_mod_${1}_${2}" >/dev/null; then
    "_mod_${1}_${2}" 2>/dev/null
  fi
  return 0
}

# _render_pass MODE: render every module once. _V[i] holds the text of module
# i ("" when hidden), _LINE the joined line, _NVIS the number shown.
_render_pass() {
  local mode=$1 i sep="" sep_painted
  _paint SEPARATOR "$SEPARATOR"; sep_painted=$REPLY
  _V=(); _LINE=""; _NVIS=0
  for (( i = 0; i < _NMODS; i++ )); do
    _render_module "${_MODS[i]}" "$mode"
    _V[i]=$REPLY
    if [[ -n "$REPLY" ]]; then
      _LINE+="${sep}${REPLY}"
      sep=$sep_painted
      _NVIS=$(( _NVIS + 1 ))
    fi
  done
}

# _width -> WIDTH: CLAUDE_LENS_WIDTH, then the terminal, then COLUMNS, then MAX_WIDTH
_width() {
  WIDTH=""
  if [[ "${CLAUDE_LENS_WIDTH:-}" =~ $_RE_UINT ]]; then
    WIDTH=$CLAUDE_LENS_WIDTH
  elif { : </dev/tty; } 2>/dev/null; then
    WIDTH=$(tput cols </dev/tty 2>/dev/null)
  fi
  [[ "$WIDTH" =~ $_RE_UINT ]] || WIDTH=${COLUMNS:-$MAX_WIDTH}
  [[ "$WIDTH" =~ $_RE_UINT ]] || WIDTH=$MAX_WIDTH
  WIDTH=$(( 10#$WIDTH ))
}

# _too_wide LINE: is the printed width (colors removed, characters counted)
# larger than WIDTH?
_too_wide() {
  _strip_ansi "$1"
  _vlen "$REPLY"
  (( REPLY > WIDTH ))
}

lens_render() {
  local oldf mod i line1="" line2="" sep1 sep2 sep_painted shown
  _detect_utf8
  _width
  # module names: split on whitespace without glob expansion, keep plain names
  _MODS=(); _NMODS=0
  oldf=$-; set -f
  for mod in $MODULES; do
    case "$mod" in ""|*[!abcdefghijklmnopqrstuvwxyz_]*) continue ;; esac
    _MODS[_NMODS]=$mod; _NMODS=$(( _NMODS + 1 ))
  done
  [[ "$oldf" == *f* ]] || set +f

  _render_pass full
  if _too_wide "$_LINE"; then
    _render_pass compact
    if (( SECOND_LINE_BREAK > 0 )) && _too_wide "$_LINE"; then
      # two lines, split by the modules that actually rendered
      _paint SEPARATOR "$SEPARATOR"; sep_painted=$REPLY
      sep1="" sep2="" shown=0
      for (( i = 0; i < _NMODS; i++ )); do
        [[ -n "${_V[i]}" ]] || continue
        if (( shown < SECOND_LINE_BREAK )); then
          line1+="${sep1}${_V[i]}"; sep1=$sep_painted
        else
          line2+="${sep2}${_V[i]}"; sep2=$sep_painted
        fi
        shown=$(( shown + 1 ))
      done
      printf '%s\n%s' "$line1" "$line2"
      return 0
    fi
  fi
  printf '%s' "$_LINE"
}

# main is a thin name for lens_main: a config that defines its own `main`
# (a plausible name for a shell function) cannot break the entry point. Names
# starting with `_` or `lens_` are reserved for the script (modules.md).
main() { lens_main "$@"; }

lens_main() {
  [[ -n "$LENS_CONF" ]] || lens_init_env
  lens_load_global
  lens_read_payload
  lens_load_project
  lens_apply_preset
  lens_apply_defaults
  lens_project_protect
  lens_theme
  lens_colours
  lens_render
  return 0
}

# Run only when executed, not when sourced (tests and the preview tool source it).
# The config is sourced here, at top level, so its declare/typeset are global.
if [[ "${BASH_SOURCE[0]:-$0}" == "$0" ]]; then
  lens_init_env
  source "$LENS_CONF" 2>/dev/null
  LENS_CONF_LOADED=1
  lens_main "$@"
fi
