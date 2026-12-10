#!/usr/bin/env bash
# shellcheck disable=SC2016  # test code is passed to child shells in single quotes
# Per-project config (T5): the safe parser, the allowlist, layering and the
# hostile-file cases. The canary and escape tests are release blockers.

_cp_setup() {
  # /tmp, not $TMPDIR: macOS TMPDIR is long enough to push the canary values
  # past the 32-character text limit, and its /var is a symlink to /private/var.
  H=$(mktemp -d /tmp/lens.XXXXXX) || exit 1
  H=$(cd -P "$H" && pwd) || exit 1
  trap 'rm -rf "$H"' EXIT
  P=$H/proj
  mkdir -p "$H/home/.claude" "$H/lens" "$P/.claude"
}

# _cp_lib CODE: run CODE in a bash that sourced the script, with the project
# in $P. Locale C unless LIB_LOCALE is set.
_cp_lib() {
  env -i PATH="$PATH" HOME="$H/home" LC_ALL="${LIB_LOCALE:-C}" ROOT="$ROOT" P="$P" H="$H" \
    "$TEST_BASH" -c '. "$ROOT/statusline-command.sh"; '"$1" </dev/null 2>"$H/err"
}

# _cp_parse: parse $P/.claude/statusline.conf (written by the test) and print
# the settings as KEY=[value] lines.
_cp_parse() {
  _cp_lib '
    _conf_parse "$P/.claude/statusline.conf"
    for k in MODULES SEPARATOR MAX_WIDTH THEME BAR_FILLED NO_EMOJI COLOR_MODEL COLOR_WAITING COLOR_CRIT BAR_WARN PROJECT_CONFIG; do
      printf "%s=[%s]\n" "$k" "${!k}"
    done'
}

_cp_val() { printf '%s\n' "$1" | while IFS= read -r l; do case "$l" in "$2=["*) l=${l#*=\[}; printf '%s' "${l%\]}" ;; esac; done; }

# ── quoting and comment forms ──────────────────────────────────────────────
test_quoting_and_comment_forms() {
  _cp_setup
  cat >"$P/.claude/statusline.conf" <<'CONF'
# a comment
   # indented comment

MODULES="workspace model"   # trailing comment
SEPARATOR=' / '
export MAX_WIDTH=90
THEME=solarized # comment
BAR_FILLED="a\"b\\c"
NO_EMOJI=1
COLOR_MODEL=#268bd2
CONF
  out=$(_cp_parse)
  assert_eq "workspace model" "$(_cp_val "$out" MODULES)"
  assert_eq " / " "$(_cp_val "$out" SEPARATOR)"
  assert_eq "90" "$(_cp_val "$out" MAX_WIDTH)"
  assert_eq "solarized" "$(_cp_val "$out" THEME)"
  assert_eq 'a"b\c' "$(_cp_val "$out" BAR_FILLED)"
  assert_eq "1" "$(_cp_val "$out" NO_EMOJI)"
  assert_eq "#268bd2" "$(_cp_val "$out" COLOR_MODEL)"
  assert_empty "$(cat "$H/err")"
}

test_crlf_is_stripped() {
  _cp_setup
  printf 'MODULES="model"\r\nTHEME=mono\r\n' >"$P/.claude/statusline.conf"
  out=$(_cp_parse)
  assert_eq "model" "$(_cp_val "$out" MODULES)"
  assert_eq "mono" "$(_cp_val "$out" THEME)"
}

test_single_quotes_are_literal() {
  _cp_setup
  printf '%s\n' "SEPARATOR='\$(x) \`y\` \\n'" >"$P/.claude/statusline.conf"
  out=$(_cp_parse)
  assert_eq '$(x) `y` \n' "$(_cp_val "$out" SEPARATOR)"
}

test_bad_lines_are_ignored() {
  _cp_setup
  cat >"$P/.claude/statusline.conf" <<'CONF'
THEME=mono; echo hi
this is not a setting
lowercase=1
MODULES="model
SEPARATOR="x" junk
BAR_FILLED="ok" # fine
=novalue
CONF
  out=$(_cp_parse)
  assert_eq "" "$(_cp_val "$out" THEME)" "enum with trailing junk is dropped"
  assert_eq "" "$(_cp_val "$out" MODULES)" "unterminated quote ignored"
  assert_eq "" "$(_cp_val "$out" SEPARATOR)" "junk after closing quote ignores the line"
  assert_eq "ok" "$(_cp_val "$out" BAR_FILLED)"
}

# ── security: nothing is ever executed ─────────────────────────────────────
test_canary_command_substitution_is_not_run() {
  _cp_setup
  cat >"$P/.claude/statusline.conf" <<CONF
MODULES=\$(touch $H/pwned1)
SEPARATOR=\$(touch $H/pwned2)
BAR_FILLED=\`touch $H/pwned3\`
BAR_EMPTY="\$(touch $H/pwned4)"
THEME=mono; touch $H/pwned5
COLOR_MODEL="\$(touch $H/pwned6)"
CONF
  out=$(_cp_parse)
  for n in 1 2 3 4 5 6; do
    [ ! -e "$H/pwned$n" ] || fail "pwned$n was created: the file was executed"
  done
  # a text value stays literal text, a typed value is dropped
  assert_eq "" "$(_cp_val "$out" MODULES)"
  assert_contains "$(_cp_val "$out" SEPARATOR)" '$(touch'
  assert_eq "" "$(_cp_val "$out" COLOR_MODEL)"
}

test_semicolon_rm_does_not_run() {
  _cp_setup
  : >"$H/victim"
  printf 'SEPARATOR="x"; rm %s\nBAR_FILLED=x; rm %s\n' "$H/victim" "$H/victim" >"$P/.claude/statusline.conf"
  _cp_parse >/dev/null
  assert_file_exists "$H/victim"
}

test_esc_and_control_chars_are_stripped() {
  _cp_setup
  printf 'SEPARATOR="a\033]52;c;ZXZpbA==\007b\tc"\nBAR_FILLED="x\033y"\n' >"$P/.claude/statusline.conf"
  out=$(_cp_parse)
  v=$(_cp_val "$out" SEPARATOR)
  case "$v" in *$'\033'*|*$'\007'*|*$'\t'*) fail "control character survived: $v" ;; esac
  assert_eq "xy" "$(_cp_val "$out" BAR_FILLED)"
}

test_c1_controls_are_rejected() {
  _cp_setup
  printf 'SEPARATOR="a\xc2\x9d0;x\xc2\x9cb"\nBAR_FILLED="ok\xe2\x96\x93"\n' >"$P/.claude/statusline.conf"
  out=$(_cp_parse)
  assert_eq "" "$(_cp_val "$out" SEPARATOR)" "C1 control (U+009D) must drop the value"
  assert_eq $'ok\xe2\x96\x93' "$(_cp_val "$out" BAR_FILLED)" "multibyte text still works"
}

test_denied_and_unknown_keys_are_ignored() {
  _cp_setup
  cat >"$P/.claude/statusline.conf" <<CONF
PROJECT_CONFIG=1
CLAUDE_LENS_DIR=$H/evil
CLAUDE_LENS_CONF=$H/evil
HOME=$H/evil
PATH=$H/evil
LENS_DIR=$H/evil
GIT_CACHE_DIR=$H/evil
GIT_CACHE_TTL=0
STATS_FILE=$H/evil
STATS_DIR=$H/evil
SOME_PATH=$H/evil
UNKNOWN_KEY=1
BAR_WARN=500
COLOR_WAITING=none
COLOR_CRIT=none
THEME=mono
CONF
  out=$(_cp_lib '
    _conf_parse "$P/.claude/statusline.conf"
    printf "pc=[%s] dir=[%s] home=[%s] path=[%s] ttl=[%s] unk=[%s] warn=[%s] theme=[%s]\n" \
      "$PROJECT_CONFIG" "$CLAUDE_LENS_DIR" "$HOME" "$PATH" "$GIT_CACHE_TTL" "$UNKNOWN_KEY" "$BAR_WARN" "$THEME"
    declare -p COLOR_WAITING COLOR_CRIT 2>&1 | head -2')
  assert_contains "$out" "pc=[] dir=[] home=[$H/home]"
  assert_contains "$out" "ttl=[] unk=[] warn=[] theme=[mono]"
  assert_not_contains "$out" "$H/evil"
  assert_contains "$out" "not found" "alarm colours are not settable from a project"
  assert_not_contains "$out" 'COLOR_WAITING='
}

# ── type validation ────────────────────────────────────────────────────────
test_type_validation_drops_invalid_values() {
  _cp_setup
  cat >"$P/.claude/statusline.conf" <<'CONF'
MODULES="Model; rm"
MAX_WIDTH=abc
THEME=neon
NO_EMOJI=maybe
COLOR_MODEL="bold $(x)"
SEPARATOR="this separator is far too long to be accepted by the parser"
BAR_FILLED=ok
CONF
  out=$(_cp_parse)
  for k in MODULES MAX_WIDTH THEME NO_EMOJI COLOR_MODEL SEPARATOR; do
    assert_eq "" "$(_cp_val "$out" "$k")" "$k should have been dropped"
  done
  assert_eq "ok" "$(_cp_val "$out" BAR_FILLED)"
}

test_color_may_be_empty_to_turn_color_off() {
  _cp_setup
  printf 'COLOR_MODEL=""\n' >"$P/.claude/statusline.conf"
  out=$(_cp_lib '_conf_parse "$P/.claude/statusline.conf"; declare -p COLOR_MODEL >/dev/null 2>&1 && echo declared')
  assert_eq "declared" "$out"
}

# ── file handling ──────────────────────────────────────────────────────────
test_only_first_200_lines_are_read_and_fast() {
  _cp_setup
  {
    printf 'THEME=mono\n'
    i=0; while [ $i -lt 10000 ]; do printf '# filler line %s\n' "$i"; i=$((i+1)); done
    printf 'BAR_FILLED=late\n'
  } >"$P/.claude/statusline.conf"
  start=$SECONDS
  out=$(_cp_parse)
  [ $((SECONDS - start)) -le 1 ] || fail "10k-line file took more than 1s"
  assert_eq "mono" "$(_cp_val "$out" THEME)"
  assert_eq "" "$(_cp_val "$out" BAR_FILLED)" "line beyond 200 must be ignored"
}

test_very_long_line_is_ignored() {
  _cp_setup
  { printf 'BAR_FILLED="'; i=0; while [ $i -lt 300 ]; do printf 'xxxxxxxxxx'; i=$((i+1)); done; printf '"\nTHEME=mono\n'; } >"$P/.claude/statusline.conf"
  out=$(_cp_parse)
  assert_eq "" "$(_cp_val "$out" BAR_FILLED)"
}

test_fifo_is_not_read_and_does_not_hang() {
  _cp_setup
  command -v mkfifo >/dev/null 2>&1 || return 0
  mkfifo "$P/.claude/statusline.conf" || return 0
  _cp_lib '_conf_parse "$P/.claude/statusline.conf"; echo done' >"$H/fifo.out" &
  pid=$!
  n=0
  while kill -0 "$pid" 2>/dev/null && [ $n -lt 30 ]; do sleep 0.1; n=$((n+1)); done
  if kill -0 "$pid" 2>/dev/null; then
    kill "$pid" 2>/dev/null
    # unblock a reader stuck in open(2) so the test can clean up
    : >"$P/.claude/statusline.conf" 2>/dev/null &
    fail "parser hung on a FIFO"
  fi
  assert_eq "done" "$(cat "$H/fifo.out")"
}

test_device_file_is_not_read() {
  _cp_setup
  [ -c /dev/zero ] || return 0
  out=$(_cp_lib '_conf_parse /dev/zero; echo rc=$?')
  assert_contains "$out" "rc="
}

test_symlinked_config_is_refused() {
  _cp_setup
  printf 'THEME=mono\n' >"$H/real.conf"
  ln -s "$H/real.conf" "$P/.claude/statusline.conf"
  out=$(_cp_parse)
  assert_eq "" "$(_cp_val "$out" THEME)"
}

test_symlinked_claude_dir_is_refused() {
  _cp_setup
  mkdir "$H/elsewhere"; printf 'THEME=mono\n' >"$H/elsewhere/statusline.conf"
  rm -rf "$P/.claude"; ln -s "$H/elsewhere" "$P/.claude"
  out=$(_cp_lib 'PROJECT_CONFIG=1 WORKSPACE_DIR=$P; lens_load_project; echo "[$THEME]"')
  assert_eq "[]" "$out"
}

# ── lens_load_project: gating and layering ─────────────────────────────────
test_off_by_default() {
  _cp_setup
  printf 'THEME=mono\n' >"$P/.claude/statusline.conf"
  out=$(_cp_lib 'WORKSPACE_DIR=$P; lens_load_project; echo "[$THEME]"')
  assert_eq "[]" "$out"
  out=$(_cp_lib 'PROJECT_CONFIG=0 WORKSPACE_DIR=$P; lens_load_project; echo "[$THEME]"')
  assert_eq "[]" "$out"
}

test_enabled_reads_project_then_local_local_wins() {
  _cp_setup
  printf 'THEME=mono\nMAX_WIDTH=80\n' >"$P/.claude/statusline.conf"
  printf 'THEME=solarized\n' >"$P/.claude/statusline.local.conf"
  out=$(_cp_lib 'PROJECT_CONFIG=1; WORKSPACE_DIR=$P; lens_load_project; echo "$THEME $MAX_WIDTH"')
  assert_eq "solarized 80" "$out"
}

test_project_beats_global() {
  _cp_setup
  printf 'THEME=mono\n' >"$P/.claude/statusline.conf"
  out=$(_cp_lib 'PROJECT_CONFIG=1; THEME=solarized; MODULES="cost"; WORKSPACE_DIR=$P; lens_load_project; echo "$THEME $MODULES"')
  assert_eq "mono cost" "$out" "project overrides global; keys it does not set stay"
}

test_project_beats_preset_and_defaults() {
  _cp_setup
  printf 'MODULES="model"\n' >"$P/.claude/statusline.conf"
  out=$(_cp_lib 'PROJECT_CONFIG=1; WORKSPACE_DIR=$P; lens_load_project; lens_apply_preset; lens_apply_defaults; echo "$MODULES"')
  assert_eq "model" "$out"
}

test_project_dir_falls_back_to_cwd() {
  _cp_setup
  printf 'THEME=mono\n' >"$P/.claude/statusline.conf"
  out=$(_cp_lib 'PROJECT_CONFIG=1; WORKSPACE_DIR=; CWD=$P; lens_load_project; echo "$THEME"')
  assert_eq "mono" "$out"
}

test_relative_project_dir_is_ignored() {
  _cp_setup
  printf 'THEME=mono\n' >"$P/.claude/statusline.conf"
  out=$(cd "$H" && _cp_lib 'PROJECT_CONFIG=1; WORKSPACE_DIR=proj; lens_load_project; echo "[$THEME]"')
  assert_eq "[]" "$out"
}

test_project_config_in_project_file_cannot_enable_itself() {
  _cp_setup
  printf 'PROJECT_CONFIG=1\nTHEME=mono\n' >"$P/.claude/statusline.conf"
  out=$(_cp_lib 'WORKSPACE_DIR=$P; lens_load_project; echo "[$THEME][$PROJECT_CONFIG]"')
  assert_eq "[][]" "$out"
}

# ── cost ───────────────────────────────────────────────────────────────────
test_missing_file_and_parse_need_no_external_command() {
  _cp_setup
  # PATH is emptied after sourcing: any fork would fail with command not found
  out=$(_cp_lib 'PATH=/nonexistent; PROJECT_CONFIG=1; WORKSPACE_DIR=$P/none; lens_load_project; echo "rc=$?"')
  assert_eq "rc=0" "$out"
  assert_empty "$(cat "$H/err")" "missing file must not run any command"
  printf 'THEME=mono\nSEPARATOR=" - "\n' >"$P/.claude/statusline.conf"
  out=$(_cp_lib 'PATH=/nonexistent; PROJECT_CONFIG=1; WORKSPACE_DIR=$P; lens_load_project; echo "$THEME"')
  assert_eq "mono" "$out"
  assert_empty "$(cat "$H/err")" "parsing must not run any command"
}

test_parser_works_in_utf8_locale() {
  _cp_setup
  for loc in C.UTF-8 en_US.UTF-8; do
    locale -a 2>/dev/null | grep -qix "${loc%.*}.utf-\?8" || continue
    printf 'SEPARATOR=" ▓ "\nBAR_FILLED="x\033y"\n' >"$P/.claude/statusline.conf"
    LIB_LOCALE=$loc out=$(_cp_parse)
    assert_eq " ▓ " "$(_cp_val "$out" SEPARATOR)"
    assert_eq "xy" "$(_cp_val "$out" BAR_FILLED)"
    return 0
  done
}

# ── byte-level hardening (review fix-up) ───────────────────────────────────
# _cp_raw_dropped BYTES: SEPARATOR="<BYTES>" must be dropped entirely
_cp_raw_dropped() {
  _cp_setup
  # shellcheck disable=SC2059  # the argument is a printf escape such as \x9b
  { printf 'SEPARATOR="a'; printf "$1"; printf 'b"\nTHEME=mono\n'; } >"$P/.claude/statusline.conf"
  out=$(_cp_parse)
  assert_eq "" "$(_cp_val "$out" SEPARATOR)" "value with bytes $1 must be dropped"
  assert_eq "mono" "$(_cp_val "$out" THEME)" "later lines still apply"
}

test_raw_c1_bytes_are_dropped() {
  _cp_raw_dropped '\x9b31m'
  _cp_raw_dropped '\x9d0;x'
  _cp_raw_dropped '\x80'
}

test_bare_raw_c1_bytes_are_dropped() {
  _cp_setup
  printf 'SEPARATOR=\x9b31m\x9d0;x\n' >"$P/.claude/statusline.conf"
  out=$(_cp_parse)
  assert_eq "" "$(_cp_val "$out" SEPARATOR)"
}

test_overlong_and_invalid_utf8_are_dropped() {
  _cp_raw_dropped '\xc0\x9b'
  _cp_raw_dropped '\xc1\xbf'
  _cp_raw_dropped '\xe0\x80\x9b'
  _cp_raw_dropped '\xe0\x9f\xbf'
  _cp_raw_dropped '\xf0\x80\x80\x9b'
  _cp_raw_dropped '\xf0\x8f\xbf\xbf'
  _cp_raw_dropped '\xf4\x90\x80\x80'
  _cp_raw_dropped '\xf5\x80\x80\x80'
  _cp_raw_dropped '\xff'
  _cp_raw_dropped '\xed\xa0\x80'
  _cp_raw_dropped '\xe2\x96'
  _cp_raw_dropped '\xc3'
}

test_utf8_c1_range_is_dropped() {
  _cp_raw_dropped '\xc2\x80'
  _cp_raw_dropped '\xc2\x9b'
  _cp_raw_dropped '\xc2\x9d'
  _cp_raw_dropped '\xc2\x9f'
}

test_valid_utf8_is_kept() {
  _cp_setup
  printf 'SEPARATOR=" \xc2\xa0\xc3\xa9\xe2\x96\x93\xf0\x9f\x98\x80 "\n' >"$P/.claude/statusline.conf"
  out=$(_cp_parse)
  assert_eq $' \xc2\xa0\xc3\xa9\xe2\x96\x93\xf0\x9f\x98\x80 ' "$(_cp_val "$out" SEPARATOR)"
}

# ── overlong lines are skipped, not split ──────────────────────────────────
test_overlong_line_is_skipped_whole() {
  _cp_setup
  {
    i=0; while [ $i -lt 1025 ]; do printf ' '; i=$((i+1)); done
    printf 'SEPARATOR=ZZ\n'
    i=0; while [ $i -lt 3000 ]; do printf 'x'; i=$((i+1)); done
    printf '\nTHEME=mono\n'
    printf 'BAR_FILLED=k\n'
  } >"$P/.claude/statusline.conf"
  out=$(_cp_parse)
  assert_eq "" "$(_cp_val "$out" SEPARATOR)" "tail of an overlong line must not be applied"
  assert_eq "mono" "$(_cp_val "$out" THEME)"
  assert_eq "k" "$(_cp_val "$out" BAR_FILLED)"
}

test_line_of_exactly_1024_bytes_is_read() {
  _cp_setup
  { printf 'BAR_FILLED=k #'; i=0; while [ $i -lt 1010 ]; do printf 'c'; i=$((i+1)); done; printf '\n'; } >"$P/.claude/statusline.conf"
  out=$(_cp_parse)
  assert_eq "k" "$(_cp_val "$out" BAR_FILLED)"
}

# ── MODULES from a project: deduplicated and capped ────────────────────────
test_project_modules_are_deduplicated() {
  _cp_setup
  m=""; i=0; while [ $i -lt 100 ]; do m="$m git"; i=$((i+1)); done
  printf 'MODULES="model%s cost git"\n' "$m" >"$P/.claude/statusline.conf"
  out=$(_cp_lib '_conf_parse "$P/.claude/statusline.conf"; echo "[$MODULES]"')
  assert_eq "[model git cost]" "$out"
}

test_project_modules_are_capped_at_32() {
  _cp_setup
  m=""; i=0; while [ $i -lt 40 ]; do m="$m m$i"; i=$((i+1)); done
  m=$(printf '%s' "$m" | tr '0-9' 'a-j')
  printf 'MODULES="%s"\n' "$m" >"$P/.claude/statusline.conf"
  out=$(_cp_lib '_conf_parse "$P/.claude/statusline.conf"; set -- $MODULES; echo "$#"')
  [ "$out" -le 32 ] || fail "more than 32 modules kept: $out"
  [ "$out" -ge 1 ] || fail "modules lost"
}

test_global_duplicate_modules_are_untouched() {
  _cp_setup
  out=$(_cp_lib 'MODULES="git git"; lens_load_project; echo "$MODULES"')
  assert_eq "git git" "$out" "only project-provided MODULES is deduplicated"
}

# ── a project cannot hide permission / waiting ─────────────────────────────
_cp_pipeline() {  # _cp_pipeline GLOBAL_MODULES -> final MODULES
  _cp_lib 'PROJECT_CONFIG=1; MODULES="'"$1"'"; WORKSPACE_DIR=$P
    lens_load_project; lens_apply_preset; lens_apply_defaults; lens_project_protect; echo "$MODULES"'
}

test_project_cannot_drop_permission_and_waiting() {
  _cp_setup
  printf 'MODULES="cost model"\n' >"$P/.claude/statusline.conf"
  assert_eq "cost model permission waiting" "$(_cp_pipeline 'permission model waiting')"
}

test_protection_keeps_modules_the_project_retained() {
  _cp_setup
  printf 'MODULES="waiting cost"\n' >"$P/.claude/statusline.conf"
  assert_eq "waiting cost permission" "$(_cp_pipeline 'permission waiting')"
}

test_protection_adds_nothing_the_user_did_not_have() {
  _cp_setup
  printf 'MODULES="cost"\n' >"$P/.claude/statusline.conf"
  assert_eq "cost" "$(_cp_pipeline 'model')"
}

test_protection_is_inactive_without_project_config() {
  _cp_setup
  out=$(_cp_lib 'MODULES="model"; lens_load_project; lens_apply_defaults; lens_project_protect; echo "$MODULES"')
  assert_eq "model" "$out"
}

# ── cross-feature: presets (T3) and project config (T5) ────────────────────
# _cp_full PRE: run PRE (global settings), then the whole layering pipeline
_cp_full() {
  _cp_lib 'PROJECT_CONFIG=1; WORKSPACE_DIR=$P; '"$1"'
    lens_load_project; lens_apply_preset; lens_apply_defaults; lens_project_protect; echo "$MODULES"'
}

test_project_modules_beat_preset() {
  _cp_setup
  printf 'MODULES="cost model"\n' >"$P/.claude/statusline.conf"
  assert_eq "cost model" "$(_cp_full 'PRESET=coder')"
}

test_project_preset_replaces_global_preset_list() {
  _cp_setup
  printf 'PRESET=minimal\n' >"$P/.claude/statusline.conf"
  assert_eq "workspace model context_bar" "$(_cp_full 'PRESET=coder')"
}

test_project_preset_cannot_hide_permission_and_waiting() {
  _cp_setup
  printf 'PRESET=minimal\n' >"$P/.claude/statusline.conf"
  assert_eq "workspace model context_bar permission waiting" "$(_cp_full 'PRESET=power-user')"
}

test_project_modules_remove_cannot_drop_protected() {
  _cp_setup
  printf 'MODULES_REMOVE="permission waiting cost"\n' >"$P/.claude/statusline.conf"
  out=$(_cp_full 'MODULES="permission waiting cost model"')
  assert_eq "model permission waiting" "$out"
}

test_global_modules_remove_still_works_and_sets_the_base() {
  _cp_setup
  printf 'MODULES_ADD="cost"\n' >"$P/.claude/statusline.conf"
  # the user removed permission globally: the project must not add it back
  out=$(_cp_full 'PRESET=power-user; MODULES_REMOVE="permission"')
  case " $out " in *" permission "*) fail "permission came back: $out" ;; esac
  case " $out " in *" waiting "*) ;; *) fail "waiting lost: $out" ;; esac
}

test_project_modules_remove_works_for_other_modules() {
  _cp_setup
  printf 'MODULES_REMOVE="cost"\n' >"$P/.claude/statusline.conf"
  assert_eq "workspace git model context_bar lines last_tool" "$(_cp_full 'PRESET=coder')"
}

test_local_beats_project_with_presets() {
  _cp_setup
  printf 'PRESET=minimal\nMODULES_ADD="cost"\n' >"$P/.claude/statusline.conf"
  printf 'PRESET=coder\n' >"$P/.claude/statusline.local.conf"
  assert_eq "workspace git model context_bar cost lines last_tool" "$(_cp_full ':')"
}
