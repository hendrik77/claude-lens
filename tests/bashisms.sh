#!/usr/bin/env bash
# Lint for constructs that break the bash 3.2 / BSD baseline (ADR-0003).
# Greps shell files for a blocklist; known leftovers of v1.0 are listed in
# tests/bashisms.allow as "file:line  # reason". Exit 1 on any new hit.
#
#   tests/bashisms.sh [FILE...]     default: all shell files in the repo

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
# Files that contain the blocklisted text on purpose (the lint and its test).
EXCLUDE="tests/bashisms.sh
tests/unit/test_bashisms.sh"
ALLOW="$HERE/bashisms.allow"

# Blocklist: tests/bashisms.patterns (label@@regex). Lines that are only
# comments in the scanned files are skipped.
PATTERNS_FILE="$HERE/bashisms.patterns"


cd "$ROOT" || exit 2

if [ $# -gt 0 ]; then
  FILES="$*"
else
  FILES=$(
    { find . -name '*.sh' -not -path './.git/*' -not -path './node_modules/*'
      find ./bin ./tests/stubs -type f 2>/dev/null
    } | sed 's|^\./||' | sort -u | grep -vxF "$EXCLUDE"
  )
fi

# allowed FILE LINE_TEXT: the allowlist holds "file@@trimmed line text" entries
# (anything after " # " is a comment), so entries survive line renumbering.
allowed() {
  [ -f "$ALLOW" ] || return 1
  local entry want
  want="$1@@$(printf '%s' "$2" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  while IFS= read -r entry || [ -n "$entry" ]; do
    case "$entry" in ''|'#'*) continue ;; esac
    entry=${entry%% # *}
    entry=${entry%"${entry##*[![:space:]]}"}
    [ "$entry" = "$want" ] && return 0
  done <"$ALLOW"
  return 1
}

bad=0
for f in $FILES; do
  [ -f "$f" ] || continue
  while IFS= read -r pat; do
    case "$pat" in ''|'#'*) continue ;; esac
    label=${pat%%@@*}
    re=${pat#*@@}
    hits=$(grep -nE -e "$re" "$f" 2>/dev/null | grep -vE '^[0-9]+:[[:space:]]*#')
    [ -n "$hits" ] || continue
    while IFS= read -r hit; do
      ln=${hit%%:*}
      allowed "$f" "${hit#*:}" && continue
      printf '%s:%s: %s\n    %s\n' "$f" "$ln" "$label" "${hit#*:}"
      bad=$((bad + 1))
    done <<<"$hits"
  done <"$PATTERNS_FILE"
done

if [ "$bad" -gt 0 ]; then
  printf '\nbashisms: %d problem(s)\n' "$bad" >&2
  exit 1
fi
echo "bashisms: ok"
