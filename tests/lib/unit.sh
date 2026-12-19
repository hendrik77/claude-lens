#!/usr/bin/env bash
# Executes unit tests; always started as "$TEST_BASH" tests/lib/unit.sh ...
#   unit.sh --list FILE       print the names of the test_* functions in FILE
#   unit.sh FILE FUNCTION     run one test function; exit status is the result
# Discovery happens in a subshell via `declare -F`, so nothing leaks.

LIB_DIR=$(cd "$(dirname "$0")" && pwd)

list_tests() {
  (
    # shellcheck disable=SC1090  # test files are chosen at run time
    . "$1" || exit 1
    declare -F | while read -r _ _ name; do
      case "$name" in test_*) printf '%s\n' "$name" ;; esac
    done
  )
}

if [ "$1" = "--list" ]; then
  list_tests "$2"
  exit
fi

# shellcheck source=assert.sh
. "$LIB_DIR/assert.sh"
# shellcheck disable=SC1090
. "$1" || exit 1
"$2"
