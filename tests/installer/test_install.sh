#!/usr/bin/env bash
# Tests for install.sh. Every test installs into a temp --claude-dir and a
# temp HOME; the real ~/.claude is never touched.

FIX="$ROOT/tests/fixtures/settings"

setup() {
  T=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || exit 1
  trap 'rm -rf "$T"' EXIT
  mkdir -p "$T/home"
  D="$T/home/.claude"
}

# run_install ARGS...  -> OUT (stdout+stderr), RC
run_install() {
  OUT=$(HOME="$T/home" "${TEST_BASH:-bash}" "$ROOT/install.sh" "$@" 2>&1)
  RC=$?
}

# put_settings FIXTURE   copies a fixture to $D/settings.json
put_settings() {
  mkdir -p "$D"
  cp "$FIX/$1" "$D/settings.json"
}

# tree_sum DIR   listing plus checksum of every entry; detects any change
tree_sum() {
  (cd "$1" && find . | LC_ALL=C sort | while IFS= read -r f; do
    if [ -f "$f" ] && [ ! -L "$f" ]; then cksum "$f"; else echo "$f"; fi
  done)
}

sorted() { jq -S . "$1"; }

count_backups() {
  local n=0 f
  for f in "$D"/settings.json.bak-claude-lens-*; do
    [ -e "$f" ] && n=$((n + 1))
  done
  echo "$n"
}

test_fresh_install() {
  setup
  run_install --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  assert_file_exists "$D/statusline-command.sh"
  assert_file_exists "$D/lens-hook.sh"
  assert_file_exists "$D/claude-lens/claude-lens"
  assert_file_exists "$D/statusline.conf"
  [ -x "$D/claude-lens/claude-lens" ] || fail "dispatcher not executable"
  [ -x "$D/statusline-command.sh" ] || fail "script not executable"
  cmp -s "$ROOT/statusline-command.sh" "$D/statusline-command.sh" || fail "script differs from source"
  cmp -s "$ROOT/statusline.conf.example" "$D/statusline.conf" || fail "starter config differs"
  assert_eq "bash ~/.claude/statusline-command.sh" "$(jq -r .statusLine.command "$D/settings.json")"
  assert_eq "5" "$(jq -r .statusLine.refreshInterval "$D/settings.json")"
  assert_eq "10" "$(jq '[.hooks[][].hooks[] | select(.command | contains("lens-hook.sh"))] | length' "$D/settings.json")"
  assert_eq "0" "$(count_backups)" "no backup for a new settings file"
  assert_eq "" "$(find "$D" -name '.*.??????' -o -name '*.tmp' | head -n 1)" "temp files left behind"
}

test_second_run_is_idempotent() {
  setup
  put_settings user-hooks.json
  run_install --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  cp "$D/settings.json" "$T/after1.json"
  local before
  before=$(tree_sum "$D")
  sleep 1
  run_install --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  cmp -s "$T/after1.json" "$D/settings.json" || fail "settings.json bytes changed on second run"
  assert_eq "1" "$(count_backups)" "second run must not add a backup"
  assert_eq "$before" "$(tree_sum "$D")" "tree changed on second run"
}

test_user_hooks_in_same_group_are_kept() {
  setup
  put_settings user-hooks.json
  run_install --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  local s="$D/settings.json"
  assert_eq "bash ~/bin/my-audit.sh" "$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$s")"
  assert_eq "1" "$(jq '.hooks.PreToolUse[0].hooks | length' "$s")" "our entry left the shared group"
  assert_eq "echo bash-tool" "$(jq -r '.hooks.PreToolUse[1].hooks[0].command' "$s")"
  assert_eq "notify-send idle" "$(jq -r '.hooks.Notification[0].hooks[0].command' "$s")"
  assert_eq "2" "$(jq '.hooks.Notification | length' "$s")" "ours appended after the user's group"
  # an event that only held our entry and is no longer shipped is dropped
  assert_eq "false" "$(jq '.hooks | has("SubagentStop")' "$s")"
  # exactly one lens entry per shipped event
  assert_eq "10" "$(jq '[.hooks[][].hooks[] | select(.command | contains("lens-hook.sh"))] | length' "$s")"
  # no empty groups or events
  assert_eq "0" "$(jq '[.hooks[] | select(length == 0)] | length' "$s")"
  assert_eq "0" "$(jq '[.hooks[][] | select((.hooks | length) == 0)] | length' "$s")"
}

test_other_top_level_keys_are_kept() {
  setup
  put_settings plain.json
  run_install --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  assert_eq "sonnet" "$(jq -r .model "$D/settings.json")"
  assert_eq "1" "$(jq -r .env.A "$D/settings.json")"
  assert_eq "1" "$(count_backups)"
}

test_invalid_json_aborts_without_changes() {
  setup
  put_settings invalid.json
  local before
  before=$(tree_sum "$D")
  run_install --claude-dir "$D"
  assert_status 1 "$RC" "$OUT"
  assert_contains "$OUT" "not valid JSON"
  assert_eq "$before" "$(tree_sum "$D")" "installer changed files despite invalid JSON"
}

test_non_object_json_aborts() {
  setup
  mkdir -p "$D"
  echo '[1,2]' > "$D/settings.json"
  run_install --claude-dir "$D"
  assert_status 1 "$RC" "$OUT"
  assert_eq '[1,2]' "$(cat "$D/settings.json")"
}

test_dry_run_changes_nothing() {
  setup
  put_settings user-hooks.json
  echo "# edited" >> "$D/statusline-command.sh"
  local before
  before=$(tree_sum "$D")
  run_install --dry-run --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  assert_eq "$before" "$(tree_sum "$D")" "dry run touched the tree"
  assert_contains "$OUT" "would"
  assert_contains "$OUT" "+++"
  assert_contains "$OUT" "lens-hook.sh"
}

test_dry_run_on_missing_dir_creates_nothing() {
  setup
  run_install --dry-run --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  [ ! -e "$D" ] || fail "dry run created the claude dir"
}

test_dry_run_uninstall_changes_nothing() {
  setup
  put_settings user-clean.json
  run_install --claude-dir "$D"
  local before
  before=$(tree_sum "$D")
  run_install --dry-run --uninstall --purge --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  assert_eq "$before" "$(tree_sum "$D")"
}

test_other_statusline_is_respected() {
  setup
  put_settings other-statusline.json
  run_install --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  assert_contains "$OUT" "warning"
  assert_eq "bash ~/my-status.sh" "$(jq -r .statusLine.command "$D/settings.json")"
  assert_eq "2" "$(jq -r .statusLine.padding "$D/settings.json")"
  assert_eq "10" "$(jq '[.hooks[][].hooks[]] | length' "$D/settings.json")" "hooks still installed"
}

test_force_replaces_statusline_and_uninstall_restores() {
  setup
  put_settings other-statusline.json
  run_install --force -y --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  assert_eq "bash ~/.claude/statusline-command.sh" "$(jq -r .statusLine.command "$D/settings.json")"
  assert_file_exists "$D/claude-lens/previous-statusline.json"
  assert_eq "bash ~/my-status.sh" "$(jq -r .command "$D/claude-lens/previous-statusline.json")"
  # a second forced run must not overwrite the saved original with ours
  run_install --force -y --claude-dir "$D"
  assert_eq "bash ~/my-status.sh" "$(jq -r .command "$D/claude-lens/previous-statusline.json")"
  run_install --uninstall --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  assert_eq "$(sorted "$FIX/other-statusline.json")" "$(sorted "$D/settings.json")"
}

test_uninstall_keeps_foreign_statusline() {
  setup
  put_settings other-statusline.json
  run_install --claude-dir "$D"
  run_install --uninstall --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  assert_eq "$(sorted "$FIX/other-statusline.json")" "$(sorted "$D/settings.json")"
}

test_existing_config_not_overwritten() {
  setup
  mkdir -p "$D"
  echo 'MODULES="model"' > "$D/statusline.conf"
  run_install --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  assert_eq 'MODULES="model"' "$(cat "$D/statusline.conf")"
}

test_uninstall_round_trip() {
  local fx
  for fx in plain.json user-clean.json; do
    setup
    put_settings "$fx"
    run_install --claude-dir "$D"
    assert_status 0 "$RC" "$OUT"
    run_install --uninstall --claude-dir "$D"
    assert_status 0 "$RC" "$OUT"
    assert_eq "$(sorted "$FIX/$fx")" "$(sorted "$D/settings.json")" "round trip of $fx"
    rm -rf "$T"
  done
}

test_uninstall_removes_files_keeps_user_data() {
  setup
  run_install --claude-dir "$D"
  mkdir -p "$D/lens"
  echo '{}' > "$D/lens/abc.json"
  run_install --uninstall --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  [ ! -e "$D/statusline-command.sh" ] || fail "script left"
  [ ! -e "$D/lens-hook.sh" ] || fail "hook left"
  [ ! -e "$D/claude-lens" ] || fail "claude-lens dir left"
  assert_file_exists "$D/statusline.conf"
  assert_file_exists "$D/lens/abc.json"
  assert_eq "false" "$(jq 'has("statusLine") or has("hooks")' "$D/settings.json")"
}

test_uninstall_purge() {
  setup
  run_install --claude-dir "$D"
  mkdir -p "$D/lens"
  echo '{}' > "$D/lens/abc.json"
  run_install --uninstall --purge -y --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  [ ! -e "$D/statusline.conf" ] || fail "conf left after purge"
  [ ! -e "$D/lens" ] || fail "lens dir left after purge"
}

test_upgrade_backs_up_modified_script() {
  setup
  run_install --claude-dir "$D"
  echo "# my local edit" >> "$D/statusline-command.sh"
  sleep 1
  run_install --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  assert_contains "$OUT" "backup"
  local bak n=0 f
  for f in "$D"/statusline-command.sh.bak-*; do
    [ -e "$f" ] && { bak=$f; n=$((n + 1)); }
  done
  assert_eq "1" "$n" "expected one script backup"
  assert_contains "$(cat "$bak")" "my local edit"
  cmp -s "$ROOT/statusline-command.sh" "$D/statusline-command.sh" || fail "script not overwritten"
}

test_unmodified_rerun_makes_no_script_backup() {
  setup
  run_install --claude-dir "$D"
  run_install --claude-dir "$D"
  local n=0 f
  for f in "$D"/*.bak-*; do [ -e "$f" ] && n=$((n + 1)); done
  assert_eq "0" "$n"
}

test_path_with_spaces() {
  setup
  D="$T/my dir/.claude"
  run_install --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  assert_file_exists "$D/statusline-command.sh"
  assert_eq "bash \"$D/statusline-command.sh\"" "$(jq -r .statusLine.command "$D/settings.json")"
  assert_eq "bash \"$D/lens-hook.sh\"" "$(jq -r '.hooks.Stop[0].hooks[0].command' "$D/settings.json")"
  # the stored command must survive shell word splitting as two words
  local cmd words
  cmd=$(jq -r '.hooks.Stop[0].hooks[0].command' "$D/settings.json")
  words=$(eval "set -- $cmd; echo \$#")
  assert_eq "2" "$words"
  run_install --claude-dir "$D"
  assert_eq "0" "$(count_backups)"
  run_install --uninstall --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
}

test_no_hooks() {
  setup
  run_install --no-hooks --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  [ ! -e "$D/lens-hook.sh" ] || fail "hook script installed with --no-hooks"
  assert_eq "false" "$(jq 'has("hooks")' "$D/settings.json")"
  assert_eq "true" "$(jq 'has("statusLine")' "$D/settings.json")"
}

test_refresh_interval() {
  setup
  run_install --refresh-interval 9 --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  assert_eq "9" "$(jq -r .statusLine.refreshInterval "$D/settings.json")"
  rm -rf "$T"
  # an existing refreshInterval and padding of ours are kept
  setup
  put_settings ours-old.json
  run_install --claude-dir "$D"
  assert_eq "10" "$(jq -r .statusLine.refreshInterval "$D/settings.json")"
  assert_eq "1" "$(jq -r .statusLine.padding "$D/settings.json")"
  assert_eq "false" "$(jq -r .includeCoAuthoredBy "$D/settings.json")"
  # an explicit flag wins
  run_install --refresh-interval 3 --claude-dir "$D"
  assert_eq "3" "$(jq -r .statusLine.refreshInterval "$D/settings.json")"
  assert_eq "1" "$(jq -r .statusLine.padding "$D/settings.json")"
  # 0 removes it
  run_install --refresh-interval 0 --claude-dir "$D"
  assert_eq "false" "$(jq '.statusLine | has("refreshInterval")' "$D/settings.json")"
}

test_usage_errors_exit_2() {
  setup
  run_install --bogus
  assert_status 2 "$RC" "$OUT"
  run_install --refresh-interval abc --claude-dir "$D"
  assert_status 2 "$RC" "$OUT"
  run_install --claude-dir
  assert_status 2 "$RC" "$OUT"
  run_install --purge --claude-dir "$D"
  assert_status 2 "$RC" "$OUT"
  [ ! -e "$D" ] || fail "usage error created files"
}

test_help_exits_0() {
  setup
  run_install --help
  assert_status 0 "$RC" "$OUT"
  assert_contains "$OUT" "--dry-run"
}

test_bin_dir_symlink() {
  setup
  run_install --claude-dir "$D" --bin-dir "$T/bin"
  assert_status 0 "$RC" "$OUT"
  [ -L "$T/bin/claude-lens" ] || fail "no symlink"
  local out
  out=$("${TEST_BASH:-bash}" "$T/bin/claude-lens" version)
  assert_ne "" "$out"
  run_install --uninstall --claude-dir "$D" --bin-dir "$T/bin"
  assert_status 0 "$RC" "$OUT"
  [ ! -e "$T/bin/claude-lens" ] && [ ! -L "$T/bin/claude-lens" ] || fail "symlink left"
}

test_does_not_touch_path_or_rc_files() {
  setup
  echo "# rc" > "$T/home/.bashrc"
  echo "# rc" > "$T/home/.zshrc"
  run_install --claude-dir "$D"
  assert_eq "# rc" "$(cat "$T/home/.bashrc")"
  assert_eq "# rc" "$(cat "$T/home/.zshrc")"
  assert_contains "$OUT" "PATH"
}

test_symlinked_settings_stays_symlink() {
  setup
  mkdir -p "$D" "$T/dotfiles"
  cp "$FIX/plain.json" "$T/dotfiles/settings.json"
  ln -s "$T/dotfiles/settings.json" "$D/settings.json"
  run_install --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  [ -L "$D/settings.json" ] || fail "symlink replaced by a file"
  assert_eq "true" "$(jq 'has("statusLine")' "$T/dotfiles/settings.json")"
}

test_records_version() {
  setup
  run_install --claude-dir "$D"
  assert_file_exists "$D/claude-lens/VERSION"
  assert_ne "" "$(cat "$D/claude-lens/VERSION")"
}

test_already_installed_manually_is_not_rewritten() {
  setup
  # settings that already match what we would write, but formatted differently
  mkdir -p "$D"
  run_install --claude-dir "$D"
  jq -c . "$D/settings.json" > "$T/compact.json"
  cp "$T/compact.json" "$D/settings.json"
  run_install --claude-dir "$D"
  cmp -s "$T/compact.json" "$D/settings.json" || fail "semantically equal settings were rewritten"
  assert_eq "0" "$(count_backups)"
}

test_foreign_lookalike_hook_is_not_ours() {
  setup
  mkdir -p "$D"
  cat > "$D/settings.json" <<'JSON'
{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"bash /x/my-lens-hook.sh"}]}]}}
JSON
  run_install --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  assert_eq "bash /x/my-lens-hook.sh" "$(jq -r '.hooks.Stop[0].hooks[0].command' "$D/settings.json")"
  run_install --uninstall --claude-dir "$D"
  assert_eq "bash /x/my-lens-hook.sh" "$(jq -r '.hooks.Stop[0].hooks[0].command' "$D/settings.json")"
}

test_foreign_statusline_with_same_filename_is_foreign() {
  setup
  mkdir -p "$D"
  echo '{"statusLine":{"type":"command","command":"bash ~/mine/statusline-command.sh"}}' > "$D/settings.json"
  run_install --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  assert_contains "$OUT" "warning"
  assert_eq "bash ~/mine/statusline-command.sh" "$(jq -r .statusLine.command "$D/settings.json")"
  run_install --force -y --claude-dir "$D"
  assert_eq "bash ~/mine/statusline-command.sh" "$(jq -r .command "$D/claude-lens/previous-statusline.json")"
  run_install --uninstall --claude-dir "$D"
  assert_eq "bash ~/mine/statusline-command.sh" "$(jq -r .statusLine.command "$D/settings.json")"
}

test_absolute_home_spelling_is_ours() {
  setup
  mkdir -p "$D"
  cat > "$D/settings.json" <<JSON
{"statusLine":{"type":"command","command":"bash $T/home/.claude/statusline-command.sh"}}
JSON
  run_install --claude-dir "$D"
  assert_eq "bash ~/.claude/statusline-command.sh" "$(jq -r .statusLine.command "$D/settings.json")"
  [ ! -e "$D/claude-lens/previous-statusline.json" ] || fail "own statusLine saved as previous"
}

test_uninstall_missing_dir_is_noop() {
  setup
  run_install --uninstall --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  [ ! -e "$D" ] || fail "uninstall created the dir"
  mkdir -p "$D"
  run_install --uninstall --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  [ ! -e "$D/settings.json" ] || fail "uninstall created settings.json"
}

test_concurrent_edit_aborts_write() {
  setup
  put_settings plain.json
  printf '#!/bin/sh\necho "{\\"edited\\":true}" > "%s/settings.json"\n' "$D" > "$T/hook.sh"
  chmod +x "$T/hook.sh"
  CLAUDE_LENS_INSTALL_PRE_WRITE="$T/hook.sh" run_install --claude-dir "$D"
  assert_status 1 "$RC" "$OUT"
  assert_contains "$OUT" "changed while"
  assert_eq '{"edited":true}' "$(cat "$D/settings.json")"
}

test_bin_dir_foreign_symlink_not_replaced() {
  setup
  mkdir -p "$T/bin"
  ln -s /somewhere/else "$T/bin/claude-lens"
  run_install --claude-dir "$D" --bin-dir "$T/bin"
  assert_status 0 "$RC" "$OUT"
  assert_contains "$OUT" "warning"
  assert_eq "/somewhere/else" "$(readlink "$T/bin/claude-lens")"
  run_install --uninstall --claude-dir "$D" --bin-dir "$T/bin"
  assert_eq "/somewhere/else" "$(readlink "$T/bin/claude-lens")"
}

test_uninstall_backs_up_edited_scripts() {
  setup
  run_install --claude-dir "$D"
  echo "# mine" >> "$D/statusline-command.sh"
  run_install --uninstall --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  local n=0 f
  for f in "$D"/statusline-command.sh.bak-*; do
    [ -e "$f" ] && n=$((n + 1)) && assert_contains "$(cat "$f")" "# mine"
  done
  assert_eq "1" "$n"
  n=0
  for f in "$D"/lens-hook.sh.bak-*; do [ -e "$f" ] && n=$((n + 1)); done
  assert_eq "0" "$n" "unmodified script must not be backed up"
}

test_uninstall_keeps_unrestored_previous_statusline() {
  setup
  put_settings other-statusline.json
  run_install --force -y --claude-dir "$D"
  # user switches to yet another status line afterwards
  jq '.statusLine.command = "bash ~/third.sh"' "$D/settings.json" > "$T/s.json" && cp "$T/s.json" "$D/settings.json"
  run_install --uninstall --claude-dir "$D"
  assert_status 0 "$RC" "$OUT"
  assert_eq "bash ~/third.sh" "$(jq -r .statusLine.command "$D/settings.json")"
  local n=0 f
  for f in "$D"/previous-statusline.json.bak-*; do
    [ -e "$f" ] && n=$((n + 1)) && assert_contains "$(cat "$f")" "my-status.sh"
  done
  assert_eq "1" "$n"
}

test_empty_settings_and_bad_hooks_messages() {
  setup
  mkdir -p "$D"
  : > "$D/settings.json"
  run_install --claude-dir "$D"
  assert_status 1 "$RC" "$OUT"
  assert_contains "$OUT" "empty"
  echo '{"hooks":[]}' > "$D/settings.json"
  run_install --claude-dir "$D"
  assert_status 1 "$RC" "$OUT"
  assert_contains "$OUT" "\"hooks\""
  assert_eq '{"hooks":[]}' "$(cat "$D/settings.json")"
}

test_hooks_json_commands_use_rewritable_form() {
  local bad
  bad=$(jq -r '[.hooks[][].hooks[].command | select(startswith("bash ~/.claude/") | not)] | length' "$ROOT/hooks.json")
  assert_eq "0" "$bad" "hooks.json command not in the 'bash ~/.claude/' form"
}

test_preset_option_sets_starter_config() {
  setup
  run_install --claude-dir "$D" --preset coder
  assert_status 0 "$RC" "$OUT"
  assert_eq "PRESET=coder" "$(grep -E '^PRESET=' "$D/statusline.conf")"
  assert_eq "" "$(grep -E '^(MODULES|TOKENS_COMPACT)=' "$D/statusline.conf")" "coder's keys must be commented out"
  out=$(env -i PATH="$PATH" HOME="$T/home" NO_COLOR=1 COLUMNS=200 "${TEST_BASH:-bash}" "$D/statusline-command.sh" <"$ROOT/tests/fixtures/payloads/full-subscriber.json")
  assert_contains "$out" "claude-sonnet-4-6"
}

test_preset_alias_accepted() {
  setup
  run_install --claude-dir "$D" --preset power_user
  assert_status 0 "$RC" "$OUT"
  assert_eq "PRESET=power_user" "$(grep -E '^PRESET=' "$D/statusline.conf")"
}

test_preset_unknown_is_usage_error() {
  setup
  run_install --claude-dir "$D" --preset bogus
  assert_status 2 "$RC" "$OUT"
  assert_contains "$OUT" "unknown preset"
  assert_eq "no" "$([ -e "$D" ] && echo yes || echo no)" "nothing installed"
  run_install --claude-dir "$D" --preset
  assert_status 2 "$RC" "$OUT"
}

test_preset_leaves_existing_config_alone() {
  setup
  mkdir -p "$D"
  printf 'MODULES="cost"\n' >"$D/statusline.conf"
  run_install --claude-dir "$D" --preset coder
  assert_status 0 "$RC" "$OUT"
  assert_eq 'MODULES="cost"' "$(cat "$D/statusline.conf")"
}

test_no_preset_starter_is_unchanged() {
  setup
  run_install --claude-dir "$D"
  cmp -s "$ROOT/statusline.conf.example" "$D/statusline.conf" || fail "starter config differs"
}

test_preset_starter_comments_out_every_preset_key() {
  local name fn k
  for name in minimal coder power-user; do
    setup
    fn=_preset_${name//-/_}
    run_install --claude-dir "$D" --preset "$name"
    assert_status 0 "$RC" "$OUT"
    assert_eq "PRESET=$name" "$(grep -E '^PRESET=' "$D/statusline.conf")"
    while read -r k; do
      assert_eq "" "$(grep -E "^$k=" "$D/statusline.conf")" "$name: $k must be commented out"
    done <<EOT
$(sed -n "/^$fn() {/,/^}/p" "$ROOT/statusline-command.sh" | sed -n 's/^ *_def \([A-Z_]*\) .*/\1/p')
EOT
    rm -rf "$T"
  done
  setup
  run_install --claude-dir "$D" --preset minimal
  assert_contains "$(cat "$D/statusline.conf")" "SECOND_LINE_BREAK=3" "minimal leaves SECOND_LINE_BREAK alone"
}
