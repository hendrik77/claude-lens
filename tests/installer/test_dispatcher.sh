#!/usr/bin/env bash
# Tests for bin/claude-lens (the dispatcher).

setup() {
  T=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || exit 1
  trap 'rm -rf "$T"' EXIT
  mkdir -p "$T/inst/claude-lens"
  cp "$ROOT/bin/claude-lens" "$T/inst/claude-lens/claude-lens"
  chmod +x "$T/inst/claude-lens/claude-lens"
  CL="$T/inst/claude-lens/claude-lens"
}

# add_sub NAME BODY
add_sub() {
  printf '#!/usr/bin/env bash\n%s\n' "$2" > "$T/inst/claude-lens/claude-lens-$1"
  chmod +x "$T/inst/claude-lens/claude-lens-$1"
}

run_cl() {
  OUT=$("${TEST_BASH:-bash}" "$CL" "$@" 2>&1)
  RC=$?
}

test_dispatches_with_args() {
  setup
  # shellcheck disable=SC2016  # expands inside the generated script
  add_sub hello 'echo "hello $* from $0"'
  run_cl hello a "b c"
  assert_status 0 "$RC" "$OUT"
  assert_contains "$OUT" "hello a b c from "
}

test_passes_exit_status_through() {
  setup
  add_sub fail 'exit 7'
  run_cl fail
  assert_status 7 "$RC"
}

test_unknown_command() {
  setup
  run_cl nope
  assert_status 2 "$RC" "$OUT"
  assert_contains "$OUT" "not a claude-lens command"
}

test_rejects_path_traversal() {
  setup
  add_sub ok 'echo ok'
  run_cl ../x
  assert_status 2 "$RC" "$OUT"
  assert_contains "$OUT" "invalid command name"
}

test_follows_symlinks() {
  setup
  add_sub hello 'echo via-link'
  mkdir -p "$T/bin" "$T/bin2"
  ln -s "$CL" "$T/bin/claude-lens"
  ln -s ../bin/claude-lens "$T/bin2/cl"
  OUT=$("${TEST_BASH:-bash}" "$T/bin/claude-lens" hello 2>&1)
  assert_eq "via-link" "$OUT"
  OUT=$("${TEST_BASH:-bash}" "$T/bin2/cl" hello 2>&1)
  assert_eq "via-link" "$OUT"
}

test_version_reads_installed_script() {
  setup
  printf '#!/usr/bin/env bash\nCLAUDE_LENS_VERSION="1.2.3"\n' > "$T/inst/statusline-command.sh"
  run_cl version
  assert_status 0 "$RC"
  assert_eq "1.2.3" "$OUT"
}

test_version_unknown_when_absent() {
  setup
  run_cl version
  assert_status 0 "$RC"
  assert_eq "unknown" "$OUT"
  printf '#!/usr/bin/env bash\necho no version here\n' > "$T/inst/statusline-command.sh"
  run_cl version
  assert_eq "unknown" "$OUT"
}

test_help_lists_subcommands() {
  setup
  add_sub stats 'true'
  add_sub preview 'true'
  : > "$T/inst/claude-lens/claude-lens-notexec"
  run_cl help
  assert_status 0 "$RC"
  assert_contains "$OUT" "version"
  assert_contains "$OUT" "stats"
  assert_contains "$OUT" "preview"
  assert_not_contains "$OUT" "notexec"
  run_cl
  assert_status 0 "$RC"
  assert_contains "$OUT" "usage:"
}

test_version_falls_back_to_version_file() {
  setup
  echo "2.0.1" > "$T/inst/claude-lens/VERSION"
  run_cl version
  assert_eq "2.0.1" "$OUT"
  printf 'CLAUDE_LENS_VERSION="1.2.3"\n' > "$T/inst/statusline-command.sh"
  run_cl version
  assert_eq "1.2.3" "$OUT"
}
