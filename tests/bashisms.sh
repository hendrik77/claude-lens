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

# label@@extended regex. Lines that are only comments are skipped.
PATTERNS=$(cat <<'PAT'
associative array@@(declare|typeset|local) +-[a-zA-Z]*A
mapfile / readarray@@(^|[^A-Za-z_])(mapfile|readarray)([^A-Za-z_]|$)
case conversion ${x,,} ${x^^}@@\$\{[A-Za-z_0-9]+(,,?|\^\^?)[^}]*\}
[[ -v ]]@@\[\[ +-v 
namerefs (local -n / declare -n)@@(local|declare|typeset) +-[a-zA-Z]*n 
|& pipe@@\|&
&>>@@&>>
;;& case terminator@@;;&
${x@Q} transform@@\$\{[^}]*@[QEPAaKk]\}
EPOCHSECONDS / EPOCHREALTIME@@EPOCH(SECONDS|REALTIME)
printf %(...)T@@%\([^)]*\)T
coproc@@(^|[^A-Za-z_])coproc([^A-Za-z_]|$)
wait -n@@wait +-n
negative array index@@\[-[0-9]+\]
stat -c (GNU only)@@stat +-c
date -d (GNU only)@@date +-d
sed -i (GNU/BSD differ)@@sed +-i
readlink -f (GNU only)@@readlink +-f
install -D (GNU only)@@install +-D
unquoted =~ regex with ( | or ;@@=~[[:space:]]+[^"'$[:space:]]*[(|;]
PAT
)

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

allowed() {  # allowed FILE:LINE
  [ -f "$ALLOW" ] || return 1
  local entry
  while IFS= read -r entry || [ -n "$entry" ]; do
    entry=${entry%%#*}
    entry=$(printf '%s' "$entry" | tr -d '[:space:]')
    [ "$entry" = "$1" ] && return 0
  done <"$ALLOW"
  return 1
}

bad=0
for f in $FILES; do
  [ -f "$f" ] || continue
  while IFS= read -r pat; do
    [ -n "$pat" ] || continue
    label=${pat%%@@*}
    re=${pat#*@@}
    hits=$(grep -nE -e "$re" "$f" 2>/dev/null | grep -vE '^[0-9]+:[[:space:]]*#')
    [ -n "$hits" ] || continue
    while IFS= read -r hit; do
      ln=${hit%%:*}
      allowed "$f:$ln" && continue
      printf '%s:%s: %s\n    %s\n' "$f" "$ln" "$label" "${hit#*:}"
      bad=$((bad + 1))
    done <<<"$hits"
  done <<<"$PATTERNS"
done

if [ "$bad" -gt 0 ]; then
  printf '\nbashisms: %d problem(s)\n' "$bad" >&2
  exit 1
fi
echo "bashisms: ok"
