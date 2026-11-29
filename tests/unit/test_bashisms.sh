#!/usr/bin/env bash
# shellcheck disable=SC2016  # the sample lines are literal text, not expansions
# Checks that tests/bashisms.sh flags each blocklisted construct.

_scan() {  # _scan LINE -> exit status of the lint on a file with that line
  local d f rc
  d=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || exit 1
  f=$d/sample.sh
  printf '%s\n' "$1" >"$f"
  "$TEST_BASH" "$ROOT/tests/bashisms.sh" "$f" >/dev/null 2>&1
  rc=$?
  rm -rf "$d"
  return "$rc"
}

_expect_flagged() {
  _scan "$1"
  [ $? -eq 1 ] || fail "not flagged: $1"
}

test_flags_blocklisted_constructs() {
  _expect_flagged 'declare -A map'
  _expect_flagged 'mapfile -t lines < f'
  _expect_flagged 'readarray -t lines < f'
  _expect_flagged 'x=${name,,}'
  _expect_flagged 'x=${name^^}'
  _expect_flagged '[[ -v name ]] && echo set'
  _expect_flagged 'local -n ref=other'
  _expect_flagged 'declare -n ref=other'
  _expect_flagged 'cmd |& tee log'
  _expect_flagged 'cmd &>> log'
  _expect_flagged 'case x in a) echo ;;& esac'
  _expect_flagged 'x=${name@Q}'
  _expect_flagged 'now=$EPOCHSECONDS'
  _expect_flagged "printf '%(%s)T' -1"
  _expect_flagged 'coproc foo { cat; }'
  _expect_flagged 'wait -n'
  _expect_flagged 'last=${arr[-1]}'
  _expect_flagged 'stat -c %Y f'
  _expect_flagged 'date -d yesterday'
  _expect_flagged 'sed -i s/a/b/ f'
  _expect_flagged 'readlink -f f'
  _expect_flagged 'install -D a b'
  _expect_flagged '[[ $x =~ ^[0-9]+(;[0-9]+)*$ ]]'
  _expect_flagged '[[ $x =~ ^a|b$ ]]'
  _expect_flagged 'grep -P "a(?=b)" f'
  _expect_flagged 'find . -printf "%p"'
  _expect_flagged 'sort -V list'
  _expect_flagged 'xargs -r rm'
  _expect_flagged 'declare -g VAR=1'
  _expect_flagged 'sed -r s/a+/b/ f'
  _expect_flagged 'tmp=$(mktemp)'
  _expect_flagged 'tmp=$(mktemp -d)'
  _expect_flagged 'x=${HOME/#$HOME/\~}'
  _expect_flagged 'P=$(cat <<EOF'
}

test_accepts_safe_equivalents() {
  _scan 'declare -a list=(a b)'    || fail "plain array flagged"
  _scan 're="^[0-9]+(;[0-9]+)*$"; [[ $x =~ $re ]]' || fail "variable regex flagged"
  _scan '[[ $x =~ ^[0-9]+$ ]]'      || fail "simple regex flagged"
  _scan 'tmp=$(mktemp -d "${TMPDIR:-/tmp}/x.XXXXXX")' || fail "mktemp with template flagged"
  _scan '# declare -A is mentioned in a comment' || fail "comment flagged"
}

test_repo_is_clean_apart_from_allowlist() {
  "$TEST_BASH" "$ROOT/tests/bashisms.sh" >/dev/null 2>&1 || fail "bashisms.sh reports new problems"
}
