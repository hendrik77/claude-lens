#!/usr/bin/env bash
# claude-lens installer.
#
#   ./install.sh [OPTIONS]
#
#   --dry-run              print the plan and a diff of settings.json; change nothing
#   --uninstall            remove claude-lens (keeps your config and ~/.claude/lens/)
#   --purge                with --uninstall: also delete statusline.conf and lens/
#   --claude-dir DIR       install into DIR instead of ~/.claude
#   --no-hooks             do not install lens-hook.sh or wire hooks
#   --stats                turn on the daily stats log (creates lens/stats/)
#   --no-stats             turn it off (logs are kept in lens/stats.off/)
#   --refresh-interval N   statusLine refreshInterval in seconds (default 5, 0 = none)
#   --force                replace a status line that is not claude-lens
#                          (the old one is saved and restored by --uninstall)
#   --bin-dir DIR          also symlink DIR/claude-lens to the installed CLI
#   --preset NAME          starter config uses PRESET=NAME (minimal, coder, power-user)
#   -y                     do not ask for confirmation
#   -h, --help             this text
#
# Exit status: 0 ok, 1 error, 2 usage. Needs bash, jq >= 1.6, cp, mv, cmp, diff.
# Runs on macOS /bin/bash 3.2 and BSD userland.

SRC_DIR=$(cd "$(dirname "$0")" && pwd) || exit 1

DRY=0 UNINSTALL=0 PURGE=0 NO_HOOKS=0 FORCE=0 YES=0 STATS=""
CLAUDE_DIR="" BIN_DIR="" PRESET=""
REFRESH=5 REFRESH_SET=0
TMP=""

usage() {
  sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
}

say() { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() { printf 'install.sh: %s\n' "$*" >&2; exit 1; }
usage_error() {
  printf 'install.sh: %s\n' "$*" >&2
  printf "Try './install.sh --help'.\n" >&2
  exit 2
}

# shellcheck disable=SC2329  # invoked through the EXIT trap
cleanup() {
  [ -n "$TMP" ] && rm -rf "$TMP"
  return 0
}
trap cleanup EXIT

# ── arguments ──────────────────────────────────────────────────────────────
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --uninstall) UNINSTALL=1 ;;
    --purge) PURGE=1 ;;
    --no-hooks) NO_HOOKS=1 ;;
    --stats) STATS=on ;;
    --no-stats) STATS=off ;;
    --force) FORCE=1 ;;
    -y|--yes) YES=1 ;;
    --claude-dir)
      [ $# -ge 2 ] || usage_error "--claude-dir needs a directory"
      CLAUDE_DIR=$2; shift ;;
    --bin-dir)
      [ $# -ge 2 ] || usage_error "--bin-dir needs a directory"
      BIN_DIR=$2; shift ;;
    --preset)
      [ $# -ge 2 ] || usage_error "--preset needs a name (minimal, coder, power-user)"
      PRESET=$2; shift ;;
    --refresh-interval)
      [ $# -ge 2 ] || usage_error "--refresh-interval needs a number"
      REFRESH=$2; REFRESH_SET=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage_error "unknown option: $1" ;;
  esac
  shift
done

case "$PRESET" in
  ''|minimal|coder|power-user|power_user) ;;
  *) usage_error "unknown preset: $PRESET (use minimal, coder or power-user)" ;;
esac
case "$REFRESH" in
  ''|*[!0-9]*) usage_error "--refresh-interval must be a whole number of seconds" ;;
esac
[ "$PURGE" -eq 1 ] && [ "$UNINSTALL" -eq 0 ] && usage_error "--purge only works with --uninstall"

# ── environment checks ─────────────────────────────────────────────────────
command -v jq >/dev/null 2>&1 || die "jq is required (apt install jq / brew install jq)"
jqv=$(jq --version 2>/dev/null)
jqv=${jqv#jq-}
jq_major=${jqv%%.*}
jq_rest=${jqv#*.}
jq_minor=${jq_rest%%[!0-9]*}
case "$jq_major$jq_minor" in
  ''|*[!0-9]*) die "cannot parse jq version '$jqv'" ;;
esac
if [ "$jq_major" -lt 1 ] || { [ "$jq_major" -eq 1 ] && [ "${jq_minor:-0}" -lt 6 ]; }; then
  die "jq 1.6 or newer is required (found $jqv)"
fi

[ -n "$CLAUDE_DIR" ] || CLAUDE_DIR="${HOME:-}/.claude"
[ "$CLAUDE_DIR" != "/.claude" ] || [ -n "${HOME:-}" ] || die "HOME is not set; pass --claude-dir"
while [ "${#CLAUDE_DIR}" -gt 1 ] && [ "${CLAUDE_DIR%/}" != "$CLAUDE_DIR" ]; do
  CLAUDE_DIR=${CLAUDE_DIR%/}
done
case "$CLAUDE_DIR" in
  /*) ;;
  *) CLAUDE_DIR="$PWD/$CLAUDE_DIR" ;;
esac
case "$CLAUDE_DIR" in
  *[\"\$\`\\]*) die "--claude-dir must not contain \" \$ \` or backslash" ;;
esac
case "$CLAUDE_DIR" in
  *"
"*) die "--claude-dir must not contain a newline" ;;
esac

# Commands written to settings.json keep the portable "~/.claude" spelling
# for the default directory, otherwise an absolute, quoted path.
if [ "$CLAUDE_DIR" = "${HOME:-}/.claude" ]; then
  DIR_ARG=""
  SL_COMMAND="bash ~/.claude/statusline-command.sh"
else
  DIR_ARG=$CLAUDE_DIR
  SL_COMMAND="bash \"$CLAUDE_DIR/statusline-command.sh\""
fi

SETTINGS="$CLAUDE_DIR/settings.json"
LENS_HOME="$CLAUDE_DIR/claude-lens"
WOULD=""
[ "$DRY" -eq 1 ] && WOULD="would "

TMP=$(mktemp -d "${TMPDIR:-/tmp}/claude-lens-install.XXXXXX") || die "cannot create a temp directory"
TS=$(date +%Y%m%d-%H%M%S)

# ── helpers ────────────────────────────────────────────────────────────────
# resolve_link PATH: follow symlinks (no readlink -f on BSD)
resolve_link() {
  local p=$1 l n=0
  while [ -L "$p" ] && [ "$n" -lt 40 ]; do
    l=$(readlink "$p")
    case "$l" in
      /*) p=$l ;;
      *) p=$(dirname "$p")/$l ;;
    esac
    n=$((n + 1))
  done
  printf '%s\n' "$p"
}

# unused_path BASE: BASE, or BASE-2, BASE-3 ... that does not exist yet
unused_path() {
  local c=$1 n=1
  while [ -e "$c" ] || [ -L "$c" ]; do
    n=$((n + 1))
    c="$1-$n"
  done
  printf '%s\n' "$c"
}

# put_file SRC DEST MODE: copy through a temp file in the same directory, then mv
put_file() {
  local tmp
  tmp=$(mktemp "$(dirname "$2")/.claude-lens.XXXXXX") || return 1
  if cp "$1" "$tmp" && chmod "$3" "$tmp" && mv -f "$tmp" "$2"; then
    return 0
  fi
  rm -f "$tmp"
  return 1
}

# confirm QUESTION: asks only on a terminal and without -y
confirm() {
  [ "$YES" -eq 1 ] && return 0
  [ -t 0 ] || return 0
  local a
  printf '%s [y/N] ' "$1" >&2
  read -r a
  case "$a" in
    y|Y|yes|YES) return 0 ;;
  esac
  return 1
}

# read_version SCRIPT: print CLAUDE_LENS_VERSION assigned in SCRIPT, or nothing
read_version() {
  local line v
  [ -f "$1" ] || return 0
  line=$(grep -E '^[[:space:]]*(export[[:space:]]+)?CLAUDE_LENS_VERSION=' "$1" 2>/dev/null | head -n 1)
  [ -n "$line" ] || return 0
  v=${line#*CLAUDE_LENS_VERSION=}
  v=${v#[\"\']}
  v=${v%%[\"\' ]*}
  case "$v" in
    ''|*[\$\`\(]*) return 0 ;;
  esac
  printf '%s\n' "$v"
}

# ── settings: validate and merge ───────────────────────────────────────────
check_settings() {
  if [ -e "$SETTINGS" ]; then
    [ -s "$SETTINGS" ] || die "$SETTINGS is empty. Nothing was changed. Put {} in it or remove the file, then run again."
    jq -e 'type == "object"' "$SETTINGS" >/dev/null 2>&1 ||
      die "$SETTINGS is not valid JSON (or not a JSON object). Nothing was changed. Fix or remove it and run again."
    jq -e '(.hooks // {}) | type == "object"' "$SETTINGS" >/dev/null 2>&1 ||
      die "\"hooks\" in $SETTINGS is not a JSON object. Nothing was changed. Fix it and run again."
    cp "$SETTINGS" "$TMP/snapshot.json" || die "cannot read $SETTINGS"
    CUR="$TMP/snapshot.json"
  else
    printf '{}\n' >"$TMP/empty.json"
    CUR="$TMP/empty.json"
    rm -f "$TMP/snapshot.json"
  fi
}

write_jq_filters() {
  cat >"$TMP/common.jq" <<'JQ'
def cmd_in($list): ((try .command catch null) // "") as $c | ($c | type) == "string" and any($list[]; . == $c);
def is_ours: type == "object" and cmd_in($hook_cmds);
def is_our_statusline: type == "object" and cmd_in($sl_cmds);
# remove our entries from every group of one event; drop groups that become empty
def strip_groups:
  map(
    if type == "object" and ((.hooks | type) == "array") then
      . as $g
      | ($g.hooks | map(select(is_ours | not))) as $k
      | if ($k | length) == ($g.hooks | length) then $g
        elif ($k | length) == 0 then empty
        else $g | .hooks = $k end
    else . end);
# drop events that only became empty because we removed our entries
def drop_emptied($orig):
  with_entries(select(((.value | type) != "array") or ((.value | length) > 0) or (($orig[.key] // []) | length) == 0));
def strip_all:
  . as $cur
  | reduce (keys_unsorted[]) as $k ($cur; if (.[$k] | type) == "array" then .[$k] |= strip_groups else . end)
  | drop_emptied($cur);
JQ
  cat "$TMP/common.jq" >"$TMP/install.jq"
  cat >>"$TMP/install.jq" <<'JQ'
def rewrite_cmd:
  if $dir == "" then .
  elif startswith("bash ~/.claude/") then "bash \"" + $dir + "/" + ltrimstr("bash ~/.claude/") + "\""
  else . end;
def new_hooks:
  $h[0].hooks | map_values(map(.hooks |= map(if has("command") then .command |= rewrite_cmd else . end)));

(if $with_hooks then
   .hooks = (
     ((.hooks // {}) | strip_all) as $stripped
     | (.hooks // {}) as $orig
     | new_hooks as $new
     | (reduce ($new | keys_unsorted[]) as $k ($stripped; .[$k] = ((.[$k] // []) + $new[$k])))
     | drop_emptied($orig))
 else . end)
| if $sl_mode == "set" then
    (.statusLine) as $cur
    | .statusLine = (
        (if $cur | is_our_statusline then $cur else {} end)
        | .type = "command"
        | .command = $cmd
        | if $refresh_set then (if $refresh == null then del(.refreshInterval) else .refreshInterval = $refresh end)
          elif has("refreshInterval") or $refresh == null then .
          else .refreshInterval = $refresh end)
  else . end
JQ
  cat "$TMP/common.jq" >"$TMP/uninstall.jq"
  cat >>"$TMP/uninstall.jq" <<'JQ'
(if (has("hooks") and ((.hooks | type) == "object")) then
   (.hooks) as $orig
   | .hooks = ($orig | strip_all)
   | if (.hooks == {}) and (($orig | length) > 0) then del(.hooks) else . end
 else . end)
| if (.statusLine != null) and (.statusLine | is_our_statusline) then
    (if $prev != null then .statusLine = $prev else del(.statusLine) end)
  else . end
JQ
  {
    cat "$TMP/common.jq"
    cat <<'JQ'
if .statusLine == null then "none"
elif (.statusLine | cmd_in($sl_cmds)) then "ours"
else "other" end
JQ
  } >"$TMP/classify.jq"
}

# own_cmds NAME: JSON array of the command spellings we write for script NAME
own_cmds() {
  jq -cn --arg n "$1" --arg d "$CLAUDE_DIR" --arg h "${HOME:-}" \
    '["bash ~/.claude/\($n)", "bash \"\($d)/\($n)\"", "bash \($d)/\($n)",
      "bash \"\($h)/.claude/\($n)\"", "bash \($h)/.claude/\($n)"]'
}

# compute_settings: sets CHANGED (0/1) and writes $TMP/new.json
compute_settings() {
  write_jq_filters
  HOOK_CMDS=$(own_cmds lens-hook.sh)
  SL_CMDS=$(own_cmds statusline-command.sh)
  if [ "$UNINSTALL" -eq 1 ]; then
    local prev=null
    if [ -f "$LENS_HOME/previous-statusline.json" ] &&
       jq -e 'type == "object"' "$LENS_HOME/previous-statusline.json" >/dev/null 2>&1; then
      prev=$(jq -c . "$LENS_HOME/previous-statusline.json")
    fi
    SL_CLASS=$(jq -r --argjson hook_cmds "$HOOK_CMDS" --argjson sl_cmds "$SL_CMDS" -f "$TMP/classify.jq" "$CUR") ||
      die "could not read the settings. Nothing was changed."
    PREV_RESTORED=0
    [ "$SL_CLASS" = "ours" ] && [ "$prev" != null ] && PREV_RESTORED=1
    jq --argjson prev "$prev" --argjson hook_cmds "$HOOK_CMDS" --argjson sl_cmds "$SL_CMDS" \
       -f "$TMP/uninstall.jq" "$CUR" >"$TMP/new.json" ||
      die "could not compute the new settings. Nothing was changed."
  else
    local cls with_hooks=true refresh=null refresh_set=false
    cls=$(jq -r --argjson hook_cmds "$HOOK_CMDS" --argjson sl_cmds "$SL_CMDS" -f "$TMP/classify.jq" "$CUR") || die "could not read the settings. Nothing was changed."
    SL_MODE="set"
    SL_CLASS=$cls
    if [ "$cls" = "other" ] && [ "$FORCE" -eq 0 ]; then
      SL_MODE=keep
      warn "settings.json already has a different statusLine; leaving it alone (use --force to replace it)"
    fi
    [ "$NO_HOOKS" -eq 1 ] && with_hooks=false
    [ "$REFRESH" -gt 0 ] && refresh=$REFRESH
    [ "$REFRESH_SET" -eq 1 ] && refresh_set=true
    jq --argjson hook_cmds "$HOOK_CMDS" --argjson sl_cmds "$SL_CMDS" --arg dir "$DIR_ARG" --arg cmd "$SL_COMMAND" --arg sl_mode "$SL_MODE" \
       --argjson with_hooks "$with_hooks" --argjson refresh "$refresh" \
       --argjson refresh_set "$refresh_set" --slurpfile h "$SRC_DIR/hooks.json" \
       -f "$TMP/install.jq" "$CUR" >"$TMP/new.json" ||
      die "could not merge the settings. Nothing was changed."
  fi
  jq -S . "$CUR" >"$TMP/before.sorted" || die "could not read the settings"
  jq -S . "$TMP/new.json" >"$TMP/after.sorted" || die "merge produced invalid JSON. Nothing was changed."
  if { [ ! -e "$SETTINGS" ] && [ "$UNINSTALL" -eq 0 ]; } || ! cmp -s "$TMP/before.sorted" "$TMP/after.sorted"; then
    CHANGED=1
  else
    CHANGED=0
  fi
}

show_settings_plan() {
  if [ "$CHANGED" -eq 0 ]; then
    say "settings.json: already up to date"
    return 0
  fi
  say "${WOULD}update $SETTINGS"
  if [ "$DRY" -eq 1 ]; then
    mkdir -p "$TMP/a" "$TMP/b"
    cp "$TMP/before.sorted" "$TMP/a/settings.json"
    cp "$TMP/after.sorted" "$TMP/b/settings.json"
    (cd "$TMP" && diff -u a/settings.json b/settings.json)
  fi
  return 0
}

write_settings() {
  [ "$CHANGED" -eq 1 ] || return 0
  local target dir tmp bak
  # test hook: a script that may modify settings.json between plan and write
  [ -n "${CLAUDE_LENS_INSTALL_PRE_WRITE:-}" ] && "$CLAUDE_LENS_INSTALL_PRE_WRITE"
  if [ -f "$TMP/snapshot.json" ]; then
    cmp -s "$TMP/snapshot.json" "$SETTINGS" || die "$SETTINGS changed while the installer was running. Nothing was written; run again."
  elif [ -e "$SETTINGS" ]; then
    die "$SETTINGS appeared while the installer was running. Nothing was written; run again."
  fi
  target=$(resolve_link "$SETTINGS")
  dir=$(dirname "$target")
  mkdir -p "$dir" || die "cannot create $dir"
  if [ -e "$target" ]; then
    bak=$(unused_path "$SETTINGS.bak-claude-lens-$TS")
    cp -p "$target" "$bak" || die "cannot back up settings.json"
    say "backup: $bak"
  fi
  tmp=$(mktemp "$dir/.settings.json.XXXXXX") || die "cannot create a temp file in $dir"
  if [ -e "$target" ]; then
    cp -p "$target" "$tmp" || { rm -f "$tmp"; die "cannot preserve the mode of $SETTINGS"; }
  else
    chmod 644 "$tmp"
  fi
  if cat "$TMP/new.json" >"$tmp" && mv -f "$tmp" "$target"; then
    say "updated $SETTINGS"
  else
    rm -f "$tmp"
    die "could not write $SETTINGS (original left in place)"
  fi
}

# ── install ────────────────────────────────────────────────────────────────
# install_script NAME: copy a script, backing up a locally edited copy
install_script() {
  local name=$1 src="$SRC_DIR/$1" dest="$CLAUDE_DIR/$1" bak
  [ -f "$src" ] || die "missing $src"
  if [ -e "$dest" ] && cmp -s "$src" "$dest"; then
    return 0
  fi
  if [ -e "$dest" ]; then
    bak=$(unused_path "$dest.bak-$TS")
    say "${WOULD}back up $dest to $bak"
    warn "replacing installed $name; backup saved at $bak (if you edited it, move those edits into render_* functions in statusline.conf)"
    [ "$DRY" -eq 1 ] || cp -p "$dest" "$bak" || die "cannot back up $dest"
  fi
  say "${WOULD}install $dest"
  [ "$DRY" -eq 1 ] || put_file "$src" "$dest" 755 || die "cannot write $dest"
}

install_cli() {
  local f name
  say "${WOULD}install the CLI into $LENS_HOME"
  [ "$DRY" -eq 1 ] && return 0
  mkdir -p "$LENS_HOME" || die "cannot create $LENS_HOME"
  for f in "$SRC_DIR"/bin/claude-lens*; do
    [ -f "$f" ] || continue
    name=${f##*/}
    put_file "$f" "$LENS_HOME/$name" 755 || die "cannot write $LENS_HOME/$name"
  done
  if [ -d "$SRC_DIR/examples" ]; then
    mkdir -p "$LENS_HOME/examples" || die "cannot create $LENS_HOME/examples"
    cp -R "$SRC_DIR/examples/." "$LENS_HOME/examples/" || die "cannot copy examples"
  fi
  local v
  v=$(read_version "$SRC_DIR/statusline-command.sh")
  [ -n "$v" ] || v=unknown
  printf '%s\n' "$v" >"$LENS_HOME/VERSION" || die "cannot write VERSION"
}

save_previous_statusline() {
  [ "$SL_CLASS" = "other" ] && [ "$SL_MODE" = "set" ] || return 0
  say "${WOULD}save the previous statusLine to $LENS_HOME/previous-statusline.json"
  [ "$DRY" -eq 1 ] && return 0
  mkdir -p "$LENS_HOME" || die "cannot create $LENS_HOME"
  jq '.statusLine' "$CUR" >"$LENS_HOME/previous-statusline.json" || die "cannot save the previous statusLine"
}

install_bin_link() {
  [ -n "$BIN_DIR" ] || return 0
  local link="$BIN_DIR/claude-lens" target="$LENS_HOME/claude-lens"
  if { [ -e "$link" ] || [ -L "$link" ]; } && { [ ! -L "$link" ] || [ "$(readlink "$link")" != "$target" ]; }; then
    warn "$link exists and is not our symlink; not touching it"
    return 0
  fi
  say "${WOULD}link $link -> $target"
  [ "$DRY" -eq 1 ] && return 0
  mkdir -p "$BIN_DIR" || die "cannot create $BIN_DIR"
  [ -L "$link" ] && rm -f "$link"
  ln -s "$target" "$link" || die "cannot create $link"
}

# Stats switch (ADR-0008): logging is on while lens/stats/ exists. The
# SessionEnd hook it needs comes from hooks.json, which the settings merge
# re-applies on every run.
# Move the files of $1 into $2 without overwriting: a clashing name gets a
# numeric suffix. Then remove $1.
merge_stats_dir() {
  local f n t k
  mkdir -p "$2" || return 1
  for f in "$1"/*; do
    [ -e "$f" ] || continue
    n=${f##*/} t="$2/$n" k=1
    while [ -e "$t" ]; do t="$2/$n.$k"; k=$((k + 1)); done
    mv "$f" "$t" || return 1
  done
  rmdir "$1"
}

apply_stats() {
  local on="$CLAUDE_DIR/lens/stats" off="$CLAUDE_DIR/lens/stats.off"
  case "$STATS" in
    on)
      [ "$NO_HOOKS" -eq 0 ] || warn "--stats has no effect with --no-hooks (the log is written by the hook)"
      say "${WOULD}turn on stats ($on)"
      [ "$DRY" -eq 1 ] && return 0
      if [ -d "$off" ] && [ ! -d "$on" ]; then
        mv "$off" "$on" || die "cannot create $on"
      else
        mkdir -p "$on" || die "cannot create $on"
      fi ;;
    off)
      say "${WOULD}turn off stats (logs kept in $off)"
      [ "$DRY" -eq 1 ] && return 0
      if [ -d "$on" ]; then
        merge_stats_dir "$on" "$off" || die "cannot move $on to $off"
      fi ;;
  esac
  return 0
}

do_install() {
  check_settings
  compute_settings
  [ "$SL_MODE" = "set" ] && [ "$SL_CLASS" = "other" ] && ! confirm "Replace the existing statusLine in $SETTINGS?" &&
    die "aborted"
  say "claude-lens $(read_version "$SRC_DIR/statusline-command.sh") -> $CLAUDE_DIR"
  [ "$DRY" -eq 1 ] || mkdir -p "$CLAUDE_DIR" || die "cannot create $CLAUDE_DIR"
  install_script statusline-command.sh
  [ "$NO_HOOKS" -eq 1 ] || install_script lens-hook.sh
  install_cli
  install_bin_link
  apply_stats
  if [ ! -e "$CLAUDE_DIR/statusline.conf" ]; then
    say "${WOULD}create starter config $CLAUDE_DIR/statusline.conf"
    if [ "$DRY" -eq 0 ]; then
      if [ -n "$PRESET" ]; then
        # PRESET only fills keys the config leaves unset, so the keys a preset
        # controls are commented out in the starter config.
        # Keys each preset sets (keep in step with _preset_* in statusline-command.sh).
        case "$PRESET" in
          minimal) PRESET_KEYS="MODULES" ;;
          coder) PRESET_KEYS="MODULES|TOKENS_COMPACT" ;;
          *) PRESET_KEYS="MODULES|SECOND_LINE_BREAK" ;;
        esac
        sed -E -e "s/^# PRESET=.*/PRESET=$PRESET/" -e "s/^($PRESET_KEYS)=/# \\1=/" \
            "$SRC_DIR/statusline.conf.example" >"$CLAUDE_DIR/statusline.conf" ||
          die "cannot write the starter config"
      else
        cp "$SRC_DIR/statusline.conf.example" "$CLAUDE_DIR/statusline.conf" ||
          die "cannot write the starter config"
      fi
    fi
  fi
  save_previous_statusline
  show_settings_plan
  [ "$DRY" -eq 1 ] || write_settings
  if [ "$DRY" -eq 0 ]; then
    say "done. Restart Claude Code to pick up the changes."
    say "To run 'claude-lens' from your shell, add $LENS_HOME to PATH, or re-run with --bin-dir DIR to symlink it into a directory already on PATH. Your shell rc files were not touched."
  fi
}

# ── uninstall ──────────────────────────────────────────────────────────────
do_uninstall() {
  if [ ! -d "$CLAUDE_DIR" ]; then
    say "nothing to uninstall: $CLAUDE_DIR does not exist"
    return 0
  fi
  check_settings
  compute_settings
  if [ "$PURGE" -eq 1 ]; then
    confirm "Also delete $CLAUDE_DIR/statusline.conf and $CLAUDE_DIR/lens/?" || die "aborted"
  fi
  show_settings_plan
  [ "$DRY" -eq 1 ] || write_settings
  local f
  local bak
  for f in statusline-command.sh lens-hook.sh; do
    if [ -e "$CLAUDE_DIR/$f" ] || [ -L "$CLAUDE_DIR/$f" ]; then
      if [ -f "$SRC_DIR/$f" ] && ! cmp -s "$SRC_DIR/$f" "$CLAUDE_DIR/$f"; then
        bak=$(unused_path "$CLAUDE_DIR/$f.bak-$TS")
        say "${WOULD}back up modified $CLAUDE_DIR/$f to $bak"
        [ "$DRY" -eq 1 ] || cp -p "$CLAUDE_DIR/$f" "$bak" || die "cannot back up $CLAUDE_DIR/$f"
      fi
      say "${WOULD}remove $CLAUDE_DIR/$f"
      [ "$DRY" -eq 1 ] || rm -f "$CLAUDE_DIR/$f"
    fi
  done
  if [ -f "$LENS_HOME/previous-statusline.json" ] && [ "$PREV_RESTORED" -eq 0 ]; then
    bak=$(unused_path "$CLAUDE_DIR/previous-statusline.json.bak-$TS")
    say "${WOULD}keep the saved previous statusLine as $bak"
    [ "$DRY" -eq 1 ] || cp -p "$LENS_HOME/previous-statusline.json" "$bak" || die "cannot save previous-statusline.json"
  fi
  if [ -d "$LENS_HOME" ]; then
    say "${WOULD}remove $LENS_HOME"
    [ "$DRY" -eq 1 ] || rm -rf "$LENS_HOME"
  fi
  if [ -n "$BIN_DIR" ] && [ -L "$BIN_DIR/claude-lens" ]; then
    if [ "$(readlink "$BIN_DIR/claude-lens")" = "$LENS_HOME/claude-lens" ]; then
      say "${WOULD}remove $BIN_DIR/claude-lens"
      [ "$DRY" -eq 1 ] || rm -f "$BIN_DIR/claude-lens"
    fi
  fi
  if [ "$PURGE" -eq 1 ]; then
    for f in statusline.conf lens; do
      if [ -e "$CLAUDE_DIR/$f" ]; then
        say "${WOULD}remove $CLAUDE_DIR/$f"
        [ "$DRY" -eq 1 ] || rm -rf "${CLAUDE_DIR:?}/$f"
      fi
    done
  else
    say "kept $CLAUDE_DIR/statusline.conf and $CLAUDE_DIR/lens/ (use --purge to delete them)"
  fi
  [ "$DRY" -eq 1 ] || say "done."
}

SL_MODE="set" SL_CLASS="none" CHANGED=0 CUR="" PREV_RESTORED=0 HOOK_CMDS="" SL_CMDS=""
if [ "$UNINSTALL" -eq 1 ]; then
  do_uninstall
else
  [ -f "$SRC_DIR/hooks.json" ] || die "missing $SRC_DIR/hooks.json"
  do_install
fi
exit 0
