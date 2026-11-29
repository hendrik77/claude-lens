#!/usr/bin/env bash
# Self-test of the harness: proves the runner detects failures, honours xfail
# markers and updates goldens. Uses a fake script instead of the real one.

_mk_suite() {  # creates $T/golden/<name> cases and $T/fake.sh
  T=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || exit 1
  mkdir -p "$T/golden/good" "$T/golden/bad" "$T/golden/xf" "$T/golden/xp"
  cat >"$T/fake.sh" <<'FAKE'
#!/usr/bin/env bash
cat >/dev/null
printf 'hello'
FAKE
  local d
  for d in good bad xf xp; do printf '{}' >"$T/golden/$d/payload.json"; done
  printf 'hello\n' >"$T/golden/good/expected.plain"
  printf 'hello\n' >"$T/golden/good/expected.ansi"
  printf 'WRONG\n' >"$T/golden/bad/expected.plain"
  printf 'WRONG\n' >"$T/golden/bad/expected.ansi"
  printf 'WRONG\n' >"$T/golden/xf/expected.plain"
  printf 'WRONG\n' >"$T/golden/xf/expected.ansi"
  printf 'known bug\n' >"$T/golden/xf/xfail"
  printf 'hello\n' >"$T/golden/xp/expected.plain"
  printf 'hello\n' >"$T/golden/xp/expected.ansi"
  printf 'stale marker\n' >"$T/golden/xp/xfail"
}

_run_suite() {  # args: filter ; sets OUT and RC
  OUT=$(LENS_SCRIPT="$T/fake.sh" "$TEST_BASH" "$ROOT/tests/run.sh" \
    --suite golden --golden-dir "$T/golden" "$@" 2>&1)
  RC=$?
}

test_assert_eq_passes() {
  assert_eq "a" "a"
}

test_assert_eq_failure_is_detected() {
  ( assert_eq "a" "b" ) >/dev/null 2>&1
  assert_status 1 $? "assert_eq must fail on different values"
}

test_assert_contains_failure_is_detected() {
  ( assert_contains "abc" "x" ) >/dev/null 2>&1
  assert_status 1 $? "assert_contains must fail when needle is missing"
}

test_runner_passes_matching_golden() {
  _mk_suite
  _run_suite good
  assert_status 0 "$RC" "matching case must pass"
  assert_contains "$OUT" "ok  golden/good"
  rm -rf "$T"
}

test_runner_fails_on_mismatch() {
  _mk_suite
  _run_suite bad
  assert_ne 0 "$RC" "mismatching case must fail the run"
  assert_contains "$OUT" "FAIL golden/bad"
  rm -rf "$T"
}

test_runner_xfail_keeps_run_green() {
  _mk_suite
  _run_suite xf
  assert_status 0 "$RC" "a failing xfail case must not fail the run"
  assert_contains "$OUT" "xfail golden/xf"
  rm -rf "$T"
}

test_runner_xpass_fails_run() {
  _mk_suite
  _run_suite xp
  assert_ne 0 "$RC" "a passing xfail case must fail the run (remove the marker)"
  assert_contains "$OUT" "XPASS golden/xp"
  rm -rf "$T"
}

test_runner_update_rewrites_expected() {
  _mk_suite
  _run_suite --update bad
  assert_status 0 "$RC"
  assert_eq "hello" "$(cat "$T/golden/bad/expected.plain")" "expected.plain updated"
  rm -rf "$T"
}

test_runner_update_skips_xfail() {
  _mk_suite
  _run_suite --update xf
  assert_eq "WRONG" "$(cat "$T/golden/xf/expected.plain")" "xfail goldens are hand-written"
  rm -rf "$T"
}
