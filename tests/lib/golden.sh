#!/usr/bin/env bash
# Golden-case execution for tests/run.sh. Bash 3.2 compatible, no dependencies
# beyond what the script under test needs (jq, git).
#
# Case directory (tests/golden/<name>/):
#   payload.json | payload.ref   stdin for the script (ref names a file in
#                                tests/fixtures/payloads/)
#   conf                         becomes $HOME/.claude/statusline.conf
#   case.env                     KEY=VALUE lines added to the environment
#   lens-state.json | lens-state.ref   hook state for the payload's session
#   home/                        copied over $HOME (e.g. .claude/tasks.json)
#   expected.plain, expected.ansi
#   xfail                        marker: known bug, expected files are correct
#                                output; first line is the reason
# Placeholders @HOME@ and @REPO@ in payload and conf are replaced at run time.
#
# case.env keys with a meaning for the runner (all others go to the script):
#   COLUMNS     terminal width (also exported as STUB_COLS for the tput stub)
#   LOCALE      utf8 (default) | C | a locale name; the case is skipped when
#               the locale is not installed
#   GIT_FIXTURE clean | dirty | untracked | detached | branch | longbranch |
#               ahead-behind (main, 2 ahead / 1 behind a local bare remote) |
#               worktree (linked worktree on branch wt); builds a repo at
#               @REPO@ before the run
#   FAKE_NOW    epoch returned by the date stub and passed as CLAUDE_LENS_NOW
#               (default 1700000000)
#
# The script reads $USER and $HOSTNAME instead of forking whoami/hostname, so
# the runner sets them to the values the whoami/hostname stubs print.

GOLDEN_ESC=$(printf '\033')
GOLDEN_LOCALES=""

_golden_norm() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -d '-'; }

# golden_locale NAME -> sets GOLDEN_LOC to the LC_ALL value to use; returns 1
# if the locale is not installed. Call it directly (not in $(...)) so the
# list of installed locales is cached in GOLDEN_LOCALES.
golden_locale() {
  local want="$1" cand n
  if [ -z "$GOLDEN_LOCALES" ]; then
    GOLDEN_LOCALES=$( { echo C; locale -a 2>/dev/null; } |
      tr '[:upper:]' '[:lower:]' | tr -d '-')
  fi
  case "$want" in
    C|POSIX) GOLDEN_LOC=C; return 0 ;;
    utf8|"") set -- C.UTF-8 en_US.UTF-8 ;;
    *) set -- "$want" ;;
  esac
  for cand in "$@"; do
    n=$(_golden_norm "$cand")
    if printf '%s\n' "$GOLDEN_LOCALES" | grep -qx "$n"; then
      GOLDEN_LOC=$cand
      return 0
    fi
  done
  return 1
}

# golden_build_repo KIND DIR
golden_build_repo() {
  local kind="$1" dir="$2" base="$2"
  [ "$kind" = worktree ] && base="$dir-main"
  mkdir -p "$base" || return 1
  (
    cd "$base" || exit 1
    # keep the developer's git config out of the fixture
    export HOME="$dir" GIT_CONFIG_GLOBAL=/dev/null
    export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com
    export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
    export GIT_AUTHOR_DATE="2023-11-14T22:13:20Z" GIT_COMMITTER_DATE="2023-11-14T22:13:20Z"
    export GIT_CONFIG_NOSYSTEM=1
    git init -q . || exit 1
    git symbolic-ref HEAD refs/heads/main
    printf 'hello\n' >a.txt
    git add a.txt
    git -c commit.gpgsign=false commit -q -m init || exit 1
    case "$kind" in
      dirty)     printf 'changed\n' >>a.txt ;;
      untracked) : >b.txt ;;
      detached)  git checkout -q --detach ;;
      branch)    git checkout -q -b feature/x ;;
      longbranch) git checkout -q -b feature/very-long-branch-name-for-testing ;;
      ahead-behind)
        git clone -q --bare . "$dir-remote.git" || exit 1
        git remote add origin "$dir-remote.git"
        git fetch -q origin
        git branch -q -u origin/main
        git clone -q "$dir-remote.git" "$dir-other" || exit 1
        ( cd "$dir-other" || exit 1
          printf 'upstream\n' >u.txt; git add u.txt
          git -c commit.gpgsign=false commit -q -m upstream && git push -q origin main ) || exit 1
        git fetch -q origin
        git -c commit.gpgsign=false commit -q --allow-empty -m l1 || exit 1
        git -c commit.gpgsign=false commit -q --allow-empty -m l2 || exit 1 ;;
      worktree)
        git worktree add -q -b wt "$dir" || exit 1 ;;
    esac
  ) >/dev/null 2>&1
}

# golden_encode FILE -> stdout: file plus a newline, ESC written as \e
golden_encode() {
  { cat "$1"; printf '\n'; } | LC_ALL=C sed "s/${GOLDEN_ESC}/\\\\e/g"
}

# golden_exec CASE_DIR MODE OUTFILE ERRFILE
#   MODE is "ansi" (colour on) or "plain" (NO_COLOR=1).
#   Sets GOLDEN_RC. Returns 3 when the case must be skipped (locale missing).
golden_exec() {
  local dir="$1" mode="$2" out="$3" err="$4"
  local tmp home lens payload line key val sess loc cols="" now=1700000000
  local gitfx="" locale_name=utf8 f
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || return 99
  home="$tmp/home"; lens="$tmp/lens"
  mkdir -p "$home/.claude" "$lens"

  local extra=()
  if [ -f "$dir/case.env" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in ''|'#'*) continue ;; esac
      key=${line%%=*}; val=${line#*=}
      case "$key" in
        COLUMNS)     cols=$val; extra+=("COLUMNS=$val") ;;
        LOCALE)      locale_name=$val ;;
        GIT_FIXTURE) gitfx=$val ;;
        FAKE_NOW)    now=$val ;;
        *)           extra+=("$key=$val") ;;
      esac
    done <"$dir/case.env"
  fi

  golden_locale "$locale_name" || { rm -rf "$tmp"; return 3; }
  loc=$GOLDEN_LOC

  [ -d "$dir/home" ] && cp -R "$dir/home/." "$home/"
  [ -n "$gitfx" ] && golden_build_repo "$gitfx" "$tmp/repo"

  if [ -f "$dir/payload.ref" ]; then
    read -r f <"$dir/payload.ref"
    payload="$GOLDEN_FIXTURES/payloads/$f"
  else
    payload="$dir/payload.json"
  fi
  LC_ALL=C sed -e "s|@HOME@|$home|g" -e "s|@REPO@|$tmp/repo|g" "$payload" >"$tmp/payload"
  if [ -f "$dir/conf" ]; then
    LC_ALL=C sed -e "s|@HOME@|$home|g" -e "s|@REPO@|$tmp/repo|g" "$dir/conf" >"$home/.claude/statusline.conf"
  fi

  f=""
  [ -f "$dir/lens-state.json" ] && f="$dir/lens-state.json"
  if [ -f "$dir/lens-state.ref" ]; then
    read -r f <"$dir/lens-state.ref"
    f="$GOLDEN_FIXTURES/lens/$f"
  fi
  if [ -n "$f" ]; then
    sess=$(jq -r '.session_id // empty' "$tmp/payload" 2>/dev/null)
    [ -n "$sess" ] && cp "$f" "$lens/$sess.json"
  fi

  local envargs=(
    "PATH=$GOLDEN_STUBS:$PATH"
    "LENS_REAL_PATH=$PATH"
    "HOME=$home"
    "CLAUDE_LENS_DIR=$lens"
    "TZ=UTC"
    "LC_ALL=$loc"
    "FAKE_NOW=$now"
    "CLAUDE_LENS_NOW=$now"
    "USER=user"
    "HOSTNAME=host.example"
    "GIT_CONFIG_NOSYSTEM=1"
  )
  [ -n "$cols" ] && envargs+=("STUB_COLS=$cols")
  [ "${#extra[@]}" -gt 0 ] && envargs+=("${extra[@]}")
  [ "$mode" = "plain" ] && envargs+=("NO_COLOR=1")

  ( cd "$tmp" && env -i "${envargs[@]}" "$TEST_BASH" "$GOLDEN_SCRIPT" \
      <"$tmp/payload" >"$out" 2>"$err" )
  GOLDEN_RC=$?
  export GOLDEN_RC
  rm -rf "$tmp"
  return 0
}
