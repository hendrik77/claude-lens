#!/usr/bin/env bash
# shellcheck disable=SC2016  # test code is passed to child shells in single quotes
# Git module (T6): porcelain v2 parsing, ahead/behind, cache, safety.

_g_setup() {
  H=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || exit 1
  trap 'rm -rf "$H"' EXIT
  # shellcheck source=../lib/golden.sh
  . "$ROOT/tests/lib/golden.sh"
  mkdir -p "$H/home/.claude" "$H/lens" "$H/bin"
  REAL_GIT=$(command -v git)
  G_CWD="" G_CACHE=""
}

# _g_repo KIND -> builds $H/repo
_g_repo() { golden_build_repo "$1" "$H/repo" || fail "fixture $1"; }

# _g_wrap -- a git wrapper in $H/bin that logs every call to $H/git.log
_g_wrap() {
  : >"$H/git.log"
  cat >"$H/bin/git" <<WRAP
#!/bin/sh
echo "\$*" >>"$H/git.log"
exec "$REAL_GIT" "\$@"
WRAP
  chmod +x "$H/bin/git"
}

_g_calls() { wc -l <"$H/git.log" | tr -d ' '; }

# _g_run [VAR=value ...] -- render only the git module (width 500 = full mode;
# pass COLUMNS=1 for compact), plain text. NOW defaults to 1700000000.
_g_run() {
  printf '{"cwd":"%s","session_id":"s1"}' "${G_CWD:-$H/repo}" >"$H/payload"
  env -i PATH="$H/bin:$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" \
    CLAUDE_LENS_CACHE="${G_CACHE:-$H/cache}" TZ=UTC LC_ALL=C.UTF-8 \
    USER=user HOSTNAME=host.example CLAUDE_LENS_NOW=1700000000 NO_COLOR=1 \
    COLUMNS=500 MODULES=git GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null "$@" \
    "$TEST_BASH" "$ROOT/statusline-command.sh" <"$H/payload" 2>"$H/err"
}

_g_cachefile() {
  local f
  for f in "$H/cache"/git-*; do [ -e "$f" ] && { printf '%s' "$f"; return; }; done
}

test_clean_repo_is_just_the_branch() {
  _g_setup; _g_repo clean
  assert_eq "main" "$(_g_run)"
  assert_empty "$(cat "$H/err")"
}

test_dirty_adds_star() {
  _g_setup; _g_repo dirty
  assert_eq "main*" "$(_g_run)"
}

test_untracked_only_counts_unless_disabled() {
  _g_setup; _g_repo untracked
  assert_eq "main*" "$(_g_run)"
  assert_eq "main" "$(_g_run GIT_UNTRACKED=0 GIT_CACHE_TTL=0)"
}

test_untracked_setting_is_part_of_cache_validity() {
  _g_setup; _g_repo untracked
  assert_eq "main*" "$(_g_run)"
  assert_eq "main" "$(_g_run GIT_UNTRACKED=0)" "entry made with untracked files must not serve GIT_UNTRACKED=0"
}

test_custom_dirty_symbol() {
  _g_setup; _g_repo dirty
  assert_eq "main+" "$(_g_run GIT_DIRTY_SYMBOL=+)"
}

test_ahead_behind_full_and_compact() {
  _g_setup; _g_repo ahead-behind
  assert_eq "main ↑2↓1" "$(_g_run)"
  assert_eq "main↑2↓1" "$(_g_run COLUMNS=1 GIT_CACHE_TTL=0)"
}

test_ahead_behind_with_dirty() {
  _g_setup; _g_repo ahead-behind
  printf 'x\n' >>"$H/repo/a.txt"
  assert_eq "main* ↑2↓1" "$(_g_run)"
  assert_eq "main*↑2↓1" "$(_g_run COLUMNS=1 GIT_CACHE_TTL=0)"
}

test_ahead_behind_off_restores_old_output() {
  _g_setup; _g_repo ahead-behind
  assert_eq "main" "$(_g_run GIT_AHEAD_BEHIND=0)"
}

test_custom_ahead_behind_symbols() {
  _g_setup; _g_repo ahead-behind
  assert_eq "main +2-1" "$(_g_run GIT_AHEAD_SYMBOL=+ GIT_BEHIND_SYMBOL=-)"
}

test_detached_head_shows_short_sha() {
  _g_setup; _g_repo detached
  sha=$(git -C "$H/repo" rev-parse --short=7 HEAD)
  assert_eq "$sha" "$(_g_run)"
}

test_not_a_repo_renders_nothing_and_is_cached() {
  _g_setup
  mkdir "$H/plain"; _g_wrap
  G_CWD=$H/plain
  assert_eq "" "$(_g_run)"
  assert_eq 1 "$(_g_calls)" "first render asks git once"
  assert_eq "" "$(_g_run)"
  assert_eq 1 "$(_g_calls)" "'not a repo' must be cached"
}

test_linked_worktree() {
  _g_setup; _g_repo worktree
  assert_eq "wt" "$(_g_run)"
  printf 'x\n' >>"$H/repo/a.txt"
  assert_eq "wt*" "$(_g_run GIT_CACHE_TTL=0)"
}

test_branch_max_truncates_compact_only() {
  _g_setup; _g_repo longbranch
  assert_eq "feature/very-long-branch-name-for-testing" "$(_g_run)"
  assert_eq "feature/v…" "$(_g_run COLUMNS=1 GIT_BRANCH_MAX=10)"
  assert_eq "feature/very-long-branch-name-for-testing" "$(_g_run COLUMNS=1 GIT_BRANCH_MAX=0)"
}

test_branch_max_does_not_cut_utf8_in_c_locale() {
  _g_setup; _g_repo clean
  git -C "$H/repo" branch -m "fé-éééé"
  assert_eq "fé-é…" "$(_g_run COLUMNS=1 GIT_BRANCH_MAX=5)"
  out=$(_g_run COLUMNS=1 GIT_BRANCH_MAX=5 LC_ALL=C)
  case "$out" in *"…") ;; *) fail "no ellipsis: $out" ;; esac
  printf '%s' "$out" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || fail "invalid UTF-8 in C locale: $out"
}

test_one_status_call_uses_safe_flags() {
  _g_setup; _g_repo clean; _g_wrap
  _g_run >/dev/null
  assert_contains "$(cat "$H/git.log")" "status --porcelain=v2 --branch"
  assert_contains "$(cat "$H/git.log")" "core.fsmonitor="
  assert_eq 2 "$(_g_calls)" "status + rev-parse --git-dir"
}

test_untracked_off_passes_uno() {
  _g_setup; _g_repo clean; _g_wrap
  _g_run GIT_UNTRACKED=0 >/dev/null
  assert_contains "$(cat "$H/git.log")" "-uno"
}

test_cache_hit_makes_no_git_calls() {
  _g_setup; _g_repo dirty; _g_wrap
  assert_eq "main*" "$(_g_run)"
  n=$(_g_calls)
  assert_eq "main*" "$(_g_run)"
  assert_eq "$n" "$(_g_calls)" "second render must not call git"
  assert_ne "" "$(_g_cachefile)" "cache file written"
}

test_ttl_zero_disables_cache() {
  _g_setup; _g_repo clean; _g_wrap
  _g_run GIT_CACHE_TTL=0 >/dev/null
  _g_run GIT_CACHE_TTL=0 >/dev/null
  assert_eq 4 "$(_g_calls)"
  assert_eq "" "$(_g_cachefile)" "no cache file when TTL=0"
}

test_ttl_expiry_via_now() {
  _g_setup; _g_repo clean; _g_wrap
  _g_run >/dev/null
  n=$(_g_calls)
  _g_run CLAUDE_LENS_NOW=1700000004 >/dev/null
  assert_eq "$n" "$(_g_calls)" "age 4 < TTL 5: hit"
  _g_run CLAUDE_LENS_NOW=1700000005 >/dev/null
  assert_ne "$n" "$(_g_calls)" "age 5: expired"
}

test_commit_invalidates_cache() {
  _g_setup; _g_repo dirty
  assert_eq "main*" "$(_g_run)"
  git -C "$H/repo" -c user.name=T -c user.email=t@e.x -c commit.gpgsign=false commit -qam c
  # make the cache older than the index regardless of timestamp resolution
  touch -t 200001010000 "$(_g_cachefile)"
  assert_eq "main" "$(_g_run)"
}

test_worktree_edit_waits_for_ttl() {
  _g_setup; _g_repo clean
  assert_eq "main" "$(_g_run)"
  printf 'more\n' >>"$H/repo/a.txt"   # worktree edit only: index untouched
  assert_eq "main" "$(_g_run)"
  assert_eq "main*" "$(_g_run CLAUDE_LENS_NOW=1700000010)"
}

test_corrupt_cache_is_ignored() {
  _g_setup; _g_repo dirty
  _g_run >/dev/null
  printf 'garbage\n' >"$(_g_cachefile)"
  assert_eq "main*" "$(_g_run)"
  : >"$(_g_cachefile)"
  assert_eq "main*" "$(_g_run)"
}

test_unwritable_cache_dir_falls_back_to_uncached() {
  _g_setup; _g_repo dirty
  : >"$H/blocker"
  assert_eq "main*" "$(_g_run CLAUDE_LENS_CACHE="$H/blocker/sub")"
  assert_empty "$(cat "$H/err")"
}

test_cache_is_not_matched_by_hook_cleanup() {
  _g_setup; _g_repo clean
  G_CACHE=$H/lens/cache
  _g_run >/dev/null
  touch -t 200001010000 "$H/lens/cache"/git-*
  find "$H/lens" -maxdepth 1 -name '*.json' -mtime +7 -delete
  assert_ne "" "$(ls "$H/lens/cache"/git-* 2>/dev/null)"
}

test_fsmonitor_canary_is_not_executed() {
  _g_setup; _g_repo clean
  printf '#!/bin/sh\ntouch "%s/canary-ran"\nprintf "\\0"\n' "$H" >"$H/canary.sh"
  chmod +x "$H/canary.sh"
  git -C "$H/repo" config core.fsmonitor "$H/canary.sh"
  _g_run GIT_CACHE_TTL=0 >/dev/null
  [ ! -e "$H/canary-ran" ] || fail "core.fsmonitor program was executed"
}

test_dirty_marker_shares_git_colour_by_default() {
  _g_setup; _g_repo dirty
  printf 'COLOR_GIT="blue"\n' >"$H/home/.claude/statusline.conf"
  assert_eq $'\033[34mmain*\033[00m' "$(_g_run NO_COLOR=)"
}

test_color_git_dirty_paints_marker_separately() {
  _g_setup; _g_repo dirty
  printf 'COLOR_GIT="blue"\nCOLOR_GIT_DIRTY="red"\n' >"$H/home/.claude/statusline.conf"
  assert_eq $'\033[34mmain\033[00m\033[31m*\033[00m' "$(_g_run NO_COLOR=)"
}

test_empty_color_git_dirty_means_no_colour_for_marker() {
  _g_setup; _g_repo dirty
  printf 'COLOR_GIT="blue"\nCOLOR_GIT_DIRTY=""\n' >"$H/home/.claude/statusline.conf"
  assert_eq $'\033[34mmain\033[00m*' "$(_g_run NO_COLOR=)"
}

test_boolean_spellings() {
  _g_setup; _g_repo ahead-behind
  : >"$H/repo/b.txt"
  for v in 0 false no off; do
    assert_eq "main" "$(_g_run GIT_AHEAD_BEHIND=$v GIT_UNTRACKED=$v GIT_CACHE_TTL=0)" "off spelling $v"
  done
  for v in 1 true yes on bogus; do
    assert_eq "main* ↑2↓1" "$(_g_run GIT_AHEAD_BEHIND=$v GIT_UNTRACKED=$v GIT_CACHE_TTL=0)" "on spelling $v"
  done
}

test_checkout_other_branch_invalidates() {
  _g_setup; _g_repo clean
  assert_eq "main" "$(_g_run)"
  git -C "$H/repo" checkout -q -b other
  touch -t 200001010000 "$(_g_cachefile)"
  assert_eq "other" "$(_g_run)"
}

test_staging_and_unstaging_invalidate() {
  _g_setup; _g_repo clean
  printf 'z\n' >>"$H/repo/a.txt"
  assert_eq "main*" "$(_g_run)"
  git -C "$H/repo" add a.txt
  touch -t 200001010000 "$(_g_cachefile)"
  assert_eq "main*" "$(_g_run)"
  git -C "$H/repo" restore --staged a.txt 2>/dev/null || git -C "$H/repo" reset -q a.txt
  git -C "$H/repo" checkout -q -- a.txt
  touch -t 200001010000 "$(_g_cachefile)"
  assert_eq "main" "$(_g_run)"
}

test_subdirectory_cwd() {
  _g_setup; _g_repo dirty
  mkdir "$H/repo/sub"
  G_CWD=$H/repo/sub
  assert_eq "main*" "$(_g_run)"
  assert_eq "main*" "$(_g_run)"
  git -C "$H/repo" -c user.name=T -c user.email=t@e.x -c commit.gpgsign=false commit -qam c
  touch -t 200001010000 "$(_g_cachefile)"
  assert_eq "main" "$(_g_run)" "gitdir from a subdirectory must be absolute and watched"
}

test_truncated_cache_is_ignored() {
  _g_setup; _g_repo dirty
  _g_run >/dev/null
  f=$(_g_cachefile)
  head -n 1 "$f" >"$f.t" && mv "$f.t" "$f"
  assert_eq "main*" "$(_g_run)"
  printf 'v1 1700000000 /x\n1\trepo\tmain\t0' >"$f"
  assert_eq "main*" "$(_g_run)"
}

test_control_chars_in_cached_head_are_stripped() {
  _g_setup; _g_repo clean
  _g_run >/dev/null
  f=$(_g_cachefile)
  { head -n 1 "$f"; printf '1\trepo\tma\033[31min\t0\t0\t0\t%s\n' "$H/repo"; } >"$f.t"
  mv "$f.t" "$f"
  assert_eq "ma[31min" "$(_g_run)"
}

test_fetch_head_invalidates() {
  _g_setup; _g_repo clean
  assert_eq "main" "$(_g_run)"
  : >"$H/repo/.git/FETCH_HEAD"
  touch -t 200001010000 "$(_g_cachefile)"
  _g_wrap
  _g_run >/dev/null
  assert_ne 0 "$(_g_calls)" "FETCH_HEAD newer than cache must force a refresh"
}

test_no_temp_files_left_behind() {
  _g_setup; _g_repo clean
  _g_run >/dev/null
  assert_eq 1 "$(find "$H/cache" -type f | wc -l | tr -d ' ')"
}
