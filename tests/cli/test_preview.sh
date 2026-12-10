#!/usr/bin/env bash
# Tests for bin/claude-lens-preview. Golden output lives in tests/cli/expected/
# (LENS_UPDATE_EXPECTED=1 rewrites it from the current output; read the diff).

PV_ESC=$(printf '\033')

setup() {
  # /tmp, not $TMPDIR: macOS TMPDIR is long enough to make the 60-column
  # goldens compact. PWD is passed through env -i below so the logical path
  # (/tmp, not /private/tmp) is rendered, as on Linux.
  T=$(mktemp -d /tmp/lens.XXXXXX) || exit 1
  trap 'rm -rf "$T"' EXIT
  mkdir -p "$T/home/.claude" "$T/tmp" "$T/proj"
  PV="$ROOT/bin/claude-lens-preview"
  if locale -a 2>/dev/null | grep -qi '^c\.utf-\{0,1\}8$'; then
    PV_LOC=C.UTF-8
  else
    PV_LOC=en_US.UTF-8
  fi
}

# run_pv ARGS... : runs in a non-git directory with a fixed environment
run_pv() {
  OUT=$(cd "$T/proj" && env -i PATH="$PATH" PWD="$T/proj" HOME="$T/home" TMPDIR="$T/tmp" LC_ALL="$PV_LOC" \
    USER=user HOSTNAME=host.example ${PV_ENV:+"$PV_ENV"} \
    "${TEST_BASH:-bash}" "$PV" "$@" 2>"$T/err")
  RC=$?
  ERR=$(cat "$T/err")
}

# pv_norm: $OUT with ESC written as \e and the temp cwd as @PWD@
pv_norm() {
  printf '%s\n' "$OUT" | sed -e "s|$T/proj|@PWD@|g" -e "s/$PV_ESC/\\\\e/g"
}

# check_golden NAME: compare $OUT with tests/cli/expected/NAME
check_golden() {
  local f="$ROOT/tests/cli/expected/$1"
  if [ -n "${LENS_UPDATE_EXPECTED:-}" ]; then
    mkdir -p "$ROOT/tests/cli/expected"
    pv_norm >"$f"
  fi
  assert_file_exists "$f" "missing expected file (LENS_UPDATE_EXPECTED=1 to create)"
  local act
  act=$(pv_norm)
  assert_eq "$(cat "$f")" "$act" "output differs from $1"
}

test_golden_all_themes_color() {
  setup
  run_pv --config none --theme all --width 120,60
  assert_status 0 "$RC" "$ERR"
  assert_empty "$ERR"
  check_golden themes-color
}

test_golden_all_themes_no_color() {
  setup
  run_pv --config none --theme all --width 120,60 --no-color
  assert_status 0 "$RC" "$ERR"
  assert_not_contains "$OUT" "$PV_ESC"
  check_golden themes-plain
}

test_golden_modules_narrow() {
  setup
  run_pv --config none --theme all --width 120,50 --no-color \
    --modules "user_host workspace model tokens cost session_id rate_limit badges"
  assert_status 0 "$RC" "$ERR"
  check_golden modules-narrow
}

test_no_color_env() {
  setup
  PV_ENV=NO_COLOR=1
  run_pv --config none --theme mono
  assert_status 0 "$RC" "$ERR"
  assert_not_contains "$OUT" "$PV_ESC"
}

test_header_is_dim() {
  setup
  run_pv --config none --theme mono
  assert_contains "$OUT" "${PV_ESC}[2m── theme: mono · width 120 ──${PV_ESC}[0m"
}

test_header_plain_text() {
  setup
  run_pv --config none --theme solarized --width 80 --no-color
  assert_contains "$OUT" "── theme: solarized · width 80 ──"
}

test_theme_list_matches_script() {
  setup
  local want got
  want=$(grep "CONF_SCHEMA+=\$'THEME|enum:" "$ROOT/statusline-command.sh" |
    sed 's/.*enum:\([^|]*\)|.*/\1/' | tr ',' ' ')
  got=$("${TEST_BASH:-bash}" "$PV" --list-themes)
  assert_eq "$want" "$(printf '%s' "$got" | tr '\n' ' ' | sed 's/ $//')" "theme list out of sync"
}

test_preset_all() {
  setup
  run_pv --config none --preset all --no-color
  assert_status 0 "$RC" "$ERR"
  assert_contains "$OUT" "── preset: minimal · width 120 ──"
  assert_contains "$OUT" "── preset: coder · width 120 ──"
  assert_contains "$OUT" "── preset: power-user · width 120 ──"
  assert_not_contains "$OUT" "theme:"
}

test_preset_and_theme_cross() {
  setup
  run_pv --config none --preset coder --theme mono --no-color
  assert_status 0 "$RC" "$ERR"
  assert_contains "$OUT" "── preset: coder · theme: mono · width 120 ──"
}

test_preset_is_appended_to_config() {
  setup
  # a stub script that prints the config it was given
  mkdir -p "$T/fake/bin"
  cp "$PV" "$T/fake/bin/claude-lens-preview"
  cp -R "$ROOT/examples" "$T/fake/examples"
  # shellcheck disable=SC2016  # expands in the stub
  printf '#!/usr/bin/env bash\ncat "$CLAUDE_LENS_CONF" "$(dirname "$CLAUDE_LENS_CONF")/base.conf"\n' >"$T/fake/statusline-command.sh"
  printf 'MODEL_FULL=display_name\n' >"$T/conf"
  OUT=$(cd "$T/proj" && env HOME="$T/home" TMPDIR="$T/tmp" "${TEST_BASH:-bash}" \
    "$T/fake/bin/claude-lens-preview" --config "$T/conf" --preset coder --theme mono \
    --modules "cwd git" --no-color 2>&1)
  assert_contains "$OUT" "MODEL_FULL=display_name"
  assert_contains "$OUT" "PRESET=coder"
  assert_contains "$OUT" "THEME=mono"
  assert_contains "$OUT" "MODULES='cwd git'"
}

test_user_colors_survive_theme_switch() {
  setup
  printf 'COLOR_MODEL="38;5;196"\nMODULES="model"\n' >"$T/conf"
  run_pv --config "$T/conf" --theme all --width 120
  assert_status 0 "$RC" "$ERR"
  local n
  n=$(printf '%s\n' "$OUT" | grep -c "${PV_ESC}\[38;5;196m")
  assert_eq 4 "$n" "COLOR_MODEL should apply in every theme"
}

test_user_config_is_used() {
  setup
  printf 'MODULES="model"\n' >"$T/conf"
  run_pv --config "$T/conf" --theme default --no-color
  assert_contains "$OUT" "claude-sonnet-4-6"
  assert_not_contains "$OUT" "host"
}

test_default_config_from_env() {
  setup
  printf 'MODULES="model"\n' >"$T/home/.claude/statusline.conf"
  run_pv --theme default --no-color
  assert_contains "$OUT" "claude-sonnet-4-6"
}

test_modules_option() {
  setup
  run_pv --config none --theme default --modules "model" --no-color
  assert_contains "$OUT" "claude-sonnet-4-6"
  assert_not_contains "$OUT" "host"
}

test_nothing_written_outside_temp() {
  setup
  printf 'MODULES="model"\n' >"$T/home/.claude/statusline.conf"
  local before after
  before=$(cd "$T" && find . -type f -exec cksum {} + | sort)
  run_pv --theme all --preset all --width 120,40
  assert_status 0 "$RC" "$ERR"
  after=$(cd "$T" && find . -type f -not -path ./err -exec cksum {} + | sort)
  before=$(printf '%s\n' "$before" | grep -v ' ./err$')
  assert_eq "$before" "$after" "files changed"
  assert_empty "$(ls -A "$T/tmp")" "temp directory not cleaned up"
  assert_empty "$(ls -A "$T/proj")" "files created in cwd"
}

test_bad_payload_not_json() {
  setup
  printf 'not json\n' >"$T/p.json"
  run_pv --config none --payload "$T/p.json"
  assert_status 1 "$RC"
  assert_contains "$ERR" "--payload"
  assert_contains "$ERR" "not valid JSON"
  assert_empty "$OUT"
}

test_bad_payload_missing() {
  setup
  run_pv --config none --payload "$T/nope.json"
  assert_status 1 "$RC"
  assert_contains "$ERR" "cannot read"
}

test_custom_payload() {
  setup
  printf '{"model":{"id":"claude-opus-9","display_name":"Opus 9"}}\n' >"$T/p.json"
  run_pv --config none --payload "$T/p.json" --modules model --theme default --no-color
  assert_status 0 "$RC" "$ERR"
  assert_contains "$OUT" "claude-opus-9"
}

test_missing_config_file() {
  setup
  run_pv --config "$T/nope.conf"
  assert_status 1 "$RC"
  assert_contains "$ERR" "cannot read"
}

test_unknown_theme() {
  setup
  run_pv --theme neon
  assert_status 2 "$RC"
  assert_contains "$ERR" "unknown theme"
  assert_contains "$ERR" "solarized"
}

test_unknown_preset() {
  setup
  run_pv --preset nope
  assert_status 2 "$RC"
  assert_contains "$ERR" "unknown preset"
}

test_bad_width() {
  setup
  run_pv --width 12,abc
  assert_status 2 "$RC"
  assert_contains "$ERR" "--width"
}

test_unknown_option_and_missing_value() {
  setup
  run_pv --bogus
  assert_status 2 "$RC"
  run_pv --theme
  assert_status 2 "$RC"
}

test_help() {
  setup
  run_pv --help
  assert_status 0 "$RC"
  assert_contains "$OUT" "claude-lens preview"
}

test_dispatcher_runs_preview() {
  setup
  mkdir -p "$T/inst/claude-lens/bin" "$T/inst/claude-lens"
  cp "$ROOT/bin/claude-lens" "$ROOT/bin/claude-lens-preview" "$T/inst/claude-lens/"
  cp -R "$ROOT/examples" "$T/inst/claude-lens/examples"
  cp "$ROOT/statusline-command.sh" "$T/inst/statusline-command.sh"
  chmod +x "$T/inst/claude-lens/claude-lens" "$T/inst/claude-lens/claude-lens-preview"
  OUT=$(cd "$T/proj" && env HOME="$T/home" TMPDIR="$T/tmp" "${TEST_BASH:-bash}" \
    "$T/inst/claude-lens/claude-lens" preview --config none --theme mono --no-color 2>&1)
  assert_contains "$OUT" "── theme: mono · width 120 ──"
}

test_installer_ships_preview_and_examples() {
  setup
  (cd "$ROOT" && env HOME="$T/home" "${TEST_BASH:-bash}" ./install.sh -y --no-hooks \
    --claude-dir "$T/home/.claude" >/dev/null 2>&1) || fail "install failed"
  assert_file_exists "$T/home/.claude/claude-lens/claude-lens-preview"
  assert_file_exists "$T/home/.claude/claude-lens/examples/payload.json"
  assert_file_exists "$T/home/.claude/claude-lens/examples/lens-state.json"
  OUT=$(cd "$T/proj" && env HOME="$T/home" "${TEST_BASH:-bash}" \
    "$T/home/.claude/claude-lens/claude-lens" preview --config none --theme mono --no-color 2>&1)
  assert_contains "$OUT" "── theme: mono · width 120 ──"
}

test_config_with_return_keeps_overrides() {
  setup
  printf 'THEME=solarized\nMODULES="cwd"\nreturn 0\n' >"$T/conf"
  run_pv --config "$T/conf" --theme mono --modules "model" --no-color
  assert_status 0 "$RC" "$ERR"
  assert_contains "$OUT" "── theme: mono · width 120 ──"
  assert_contains "$OUT" "claude-sonnet-4-6"
}

test_return_in_config_theme_override() {
  setup
  printf 'COLOR_MODEL="38;5;196"\nMODULES="model"\nreturn 0\n' >"$T/conf"
  run_pv --config "$T/conf" --theme all
  assert_eq 4 "$(printf '%s\n' "$OUT" | grep -c "${PV_ESC}\[38;5;196m")"
}

test_real_tasks_json_not_shown() {
  setup
  printf '{"count": 77}\n' >"$T/home/.claude/tasks.json"
  printf '{"session_id":"s1","model":{"id":"m1"}}\n' >"$T/p.json"
  run_pv --config none --payload "$T/p.json" --modules "tasks model" --theme default --no-color
  assert_status 0 "$RC" "$ERR"
  assert_not_contains "$OUT" "77"
  assert_contains "$OUT" "m1"
}

test_modules_injection_is_literal() {
  setup
  run_pv --config none --theme default --no-color --modules "model'; touch $T/pwned; echo '
\$(touch $T/pwned2) \`touch $T/pwned3\`"
  assert_status 0 "$RC" "$ERR"
  [ ! -e "$T/pwned" ] && [ ! -e "$T/pwned2" ] && [ ! -e "$T/pwned3" ] || fail "modules value was executed"
}

test_every_flag_needs_a_value() {
  setup
  local f
  for f in --theme --preset --config --payload --width --modules; do
    run_pv "$f"
    assert_status 2 "$RC" "$f"
    assert_contains "$ERR" "$f needs a value"
  done
}

test_width_capped() {
  setup
  run_pv --width 12345
  assert_status 2 "$RC"
  assert_contains "$ERR" "--width"
}

test_help_works_via_symlink() {
  setup
  ln -s "$PV" "$T/pv-link"
  OUT=$(env HOME="$T/home" "${TEST_BASH:-bash}" "$T/pv-link" --help 2>&1)
  assert_contains "$OUT" "claude-lens preview"
}

test_sigterm_cleans_up() {
  setup
  mkdir -p "$T/fake/bin"
  cp "$PV" "$T/fake/bin/claude-lens-preview"
  cp -R "$ROOT/examples" "$T/fake/examples"
  printf '#!/usr/bin/env bash\nsleep 2\n' >"$T/fake/statusline-command.sh"
  (cd "$T/proj" && env HOME="$T/home" TMPDIR="$T/tmp" "${TEST_BASH:-bash}" \
    "$T/fake/bin/claude-lens-preview" --config none --theme mono >/dev/null 2>&1 &
   echo $! >"$T/pid")
  sleep 1
  kill -HUP "$(cat "$T/pid")" 2>/dev/null
  sleep 3
  assert_empty "$(ls -A "$T/tmp")" "temp directory left after SIGHUP"
}

test_examples_candidate_installed_dir() {
  setup
  mkdir -p "$T/inst/claude-lens"
  cp "$ROOT/bin/claude-lens-preview" "$T/inst/claude-lens/"
  cp -R "$ROOT/examples" "$T/inst/claude-lens/examples"
  cp "$ROOT/statusline-command.sh" "$T/inst/statusline-command.sh"
  OUT=$(cd "$T/proj" && env HOME="$T/home" TMPDIR="$T/tmp" "${TEST_BASH:-bash}" \
    "$T/inst/claude-lens/claude-lens-preview" --config none --theme mono --no-color 2>&1)
  assert_contains "$OUT" "── theme: mono"
}
