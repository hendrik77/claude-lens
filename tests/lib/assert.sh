#!/usr/bin/env bash
# Tiny assertion library for tests/unit/test_*.sh. Zero dependencies, bash 3.2.
# A failed assertion prints a message on stderr and exits the (sub)shell the
# test runs in, so every test function runs in its own process.

_assert_fail() {
  printf 'assertion failed: %s\n' "$1" >&2
  shift
  local line
  for line in "$@"; do printf '  %s\n' "$line" >&2; done
  exit 1
}

# assert_eq EXPECTED ACTUAL [MESSAGE]
assert_eq() {
  [ "$1" = "$2" ] && return 0
  _assert_fail "${3:-values differ}" "expected: $1" "actual:   $2"
}

# assert_ne UNEXPECTED ACTUAL [MESSAGE]
assert_ne() {
  [ "$1" != "$2" ] || _assert_fail "${3:-values are equal}" "both:     $1"
}

# assert_contains HAYSTACK NEEDLE [MESSAGE]
assert_contains() {
  case "$1" in
    *"$2"*) return 0 ;;
  esac
  _assert_fail "${3:-needle not found}" "needle:   $2" "haystack: $1"
}

# assert_not_contains HAYSTACK NEEDLE [MESSAGE]
assert_not_contains() {
  case "$1" in
    *"$2"*) _assert_fail "${3:-needle found}" "needle:   $2" "haystack: $1" ;;
  esac
  return 0
}

# assert_empty VALUE [MESSAGE]
assert_empty() {
  [ -z "$1" ] || _assert_fail "${2:-value is not empty}" "actual:   $1"
}

# assert_status EXPECTED_CODE ACTUAL_CODE [MESSAGE]
assert_status() {
  [ "$1" = "$2" ] || _assert_fail "${3:-unexpected exit status}" "expected: $1" "actual:   $2"
}

# assert_file_exists PATH [MESSAGE]
assert_file_exists() {
  [ -e "$1" ] || _assert_fail "${2:-file missing}" "path: $1"
}

# fail MESSAGE
fail() {
  _assert_fail "$1"
}
