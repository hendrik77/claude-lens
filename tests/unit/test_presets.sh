#!/usr/bin/env bash
# shellcheck disable=SC2016  # test code is passed to child shells in single quotes
# Presets (T3): PRESET layering, MODULES_ADD / MODULES_REMOVE.

PAYLOAD="$ROOT/tests/fixtures/payloads/full-subscriber.json"

_p_setup() {
  H=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || exit 1
  trap 'rm -rf "$H"' EXIT
  mkdir -p "$H/home/.claude" "$H/lens"
}

# _p CONF -- render with CONF as the global config; plain text, width 200
_p() {
  printf '%s\n' "$1" >"$H/home/.claude/statusline.conf"
  env -i PATH="$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" TZ=UTC LC_ALL=C \
    USER=user HOSTNAME=host.example CLAUDE_LENS_NOW=1700000000 NO_COLOR=1 COLUMNS=200 \
    "$TEST_BASH" "$ROOT/statusline-command.sh" <"$PAYLOAD" 2>"$H/err"
}

# _vars CONF -- print "MODULES|TOKENS_COMPACT|SECOND_LINE_BREAK" after the pipeline
_vars() {
  printf '%s\n' "$1" >"$H/conf"
  env -i PATH="$PATH" HOME="$H/home" ROOT="$ROOT" CONF="$H/conf" LC_ALL=C "$TEST_BASH" -c '
    . "$ROOT/statusline-command.sh"
    . "$CONF"; LENS_CONF_LOADED=1
    lens_apply_preset; lens_apply_defaults
    printf "%s|%s|%s" "$MODULES" "$TOKENS_COMPACT" "$SECOND_LINE_BREAK"' </dev/null
}

test_no_preset_is_default() {
  _p_setup
  assert_eq "user_host workspace tokens|numbers|0" "$(_vars '')"
}

test_unknown_preset_is_noop() {
  _p_setup
  assert_eq "user_host workspace tokens|numbers|0" "$(_vars 'PRESET=bogus')"
  assert_eq "user_host workspace tokens|numbers|0" "$(_vars 'PRESET=Coder')"
}

test_preset_contents() {
  _p_setup
  assert_eq "workspace model context_bar|numbers|0" "$(_vars 'PRESET=minimal')"
  assert_eq "workspace git model context_bar cost lines last_tool|percent|0" "$(_vars 'PRESET=coder')"
  assert_contains "$(_vars 'PRESET=power-user')" "|numbers|7"
}

test_alias_power_user() {
  _p_setup
  assert_eq "$(_vars 'PRESET=power-user')" "$(_vars 'PRESET=power_user')"
}

test_user_modules_beat_preset() {
  _p_setup
  assert_eq "cost|percent|0" "$(_vars 'PRESET=coder
MODULES="cost"')"
  assert_eq "~\$1.68" "$(_p 'PRESET=power-user
MODULES="cost"')"
}

test_user_scalars_beat_preset() {
  _p_setup
  assert_eq "workspace git model context_bar cost lines last_tool|numbers|0" \
    "$(_vars 'PRESET=coder
TOKENS_COMPACT=numbers')"
  assert_contains "$(_vars 'PRESET=power-user
SECOND_LINE_BREAK=0')" "|0"
}

test_modules_remove_and_add() {
  _p_setup
  assert_eq "workspace context_bar|numbers|0" "$(_vars 'PRESET=minimal
MODULES_REMOVE="model"')"
  assert_eq "workspace model context_bar cost|numbers|0" "$(_vars 'PRESET=minimal
MODULES_ADD="cost"')"
  assert_eq "cost workspace|numbers|0" "$(_vars 'MODULES="user_host cost"
MODULES_REMOVE="user_host"
MODULES_ADD="workspace"')"
  assert_eq "user_host workspace tokens cost|numbers|0" "$(_vars 'MODULES_ADD="cost tokens"')"
  assert_eq "user_host tokens|numbers|0" "$(_vars 'MODULES_REMOVE="workspace nosuch"')"
}

test_modules_add_renders() {
  _p_setup
  out=$(_p 'PRESET=minimal
MODULES_ADD="cost"')
  assert_contains "$out" "demo | claude-sonnet-4-6 | ▓▓░░░░░░ 23% | ~\$1.68"
}

test_preset_with_theme() {
  _p_setup
  out=$(printf 'PRESET=minimal\nTHEME=nerd-font\n' >"$H/home/.claude/statusline.conf"
    env -i PATH="$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" TZ=UTC LC_ALL=C USER=user \
      HOSTNAME=host.example CLAUDE_LENS_NOW=1700000000 COLUMNS=200 \
      "$TEST_BASH" "$ROOT/statusline-command.sh" <"$PAYLOAD")
  assert_contains "$out" "█" "nerd-font bars apply under a preset"
  assert_contains "$out" "23%"
}

test_empty_color_beats_preset_theme() {
  _p_setup
  printf 'PRESET=coder\nCOLOR_MODEL=""\n' >"$H/home/.claude/statusline.conf"
  out=$(env -i PATH="$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" TZ=UTC LC_ALL=C USER=user \
      HOSTNAME=host.example CLAUDE_LENS_NOW=1700000000 COLUMNS=200 \
      "$TEST_BASH" "$ROOT/statusline-command.sh" <"$PAYLOAD")
  assert_contains "$out" "claude-sonnet-4-6" "model text present"
  case "$out" in *$'\e'"[3"*"mclaude-sonnet-4-6"*) fail "model should be uncoloured" ;; esac
}
