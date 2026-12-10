#!/usr/bin/env bash
# shellcheck disable=SC2016
# account module: fixture ~/.claude.json via ACCOUNT_FILE, aliases, fallback, cache.

_a_setup() {
  H=$(mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX") || exit 1
  trap 'rm -rf "$H"' EXIT
  mkdir -p "$H/home/.claude" "$H/lens" "$H/bin"
}

# _a JSON CONF [ENV...] -- render the account module (plain, wide) from a fixture
_a() {
  [ -n "${H:-}" ] || _a_setup
  local json=$1 conf=$2
  shift 2
  # only touch the fixture when it changes, so the cache mtime check is honest
  [ "$(cat "$H/claude.json" 2>/dev/null)" = "$json" ] || printf '%s\n' "$json" >"$H/claude.json"
  printf 'MODULES=account\n%s\n' "$conf" >"$H/home/.claude/statusline.conf"
  env -i PATH="${A_PATH:-$PATH}" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" ACCOUNT_FILE="$H/claude.json" \
    USER=user HOSTNAME=host.example NO_COLOR=1 COLUMNS="${A_COLS:-300}" LC_ALL=C "$@" \
    "$TEST_BASH" "$ROOT/statusline-command.sh" <<<'{"session_id":"s1"}' 2>"$H/err"
}

EM='{"oauthAccount":{"emailAddress":"me@acme.com"}}'
ORG='{"oauthAccount":{"emailAddress":"me@acme.com","organizationName":"Acme Corp","displayName":"Me"}}'
PERS='{"oauthAccount":{"emailAddress":"me@gmail.com","organizationName":"me@gmail.com'"'"'s Organization"}}'

test_email_only()  { assert_eq "me@acme.com" "$(_a "$EM" "")"; }
test_email_org()   { assert_eq "me@acme.com · Acme Corp" "$(_a "$ORG" "")"; }
test_personal_org_hidden() { assert_eq "me@gmail.com" "$(_a "$PERS" "")"; }
test_styles() {
  assert_eq "Acme Corp" "$(_a "$ORG" "ACCOUNT_FULL=org")"
  assert_eq "Me" "$(_a "$ORG" "ACCOUNT_FULL=name")"
  assert_eq "me" "$(_a "$ORG" "ACCOUNT_FULL=user")"
}
test_alias_label_icon() {
  local conf='ACCOUNT_ALIASES="
  *@acme.com = Work | bold blue | 🏢"'
  assert_eq "🏢" "$(_a "$ORG" "$conf")"
  assert_eq "Work (me@acme.com)" "$(_a "$EM" 'ACCOUNT_ALIASES="*@acme.com = Work | bold blue"
ACCOUNT_FULL=label_email')"
  assert_eq "Work" "$(_a "$ORG" 'ACCOUNT_ALIASES="org:Acme* = Work
*@acme.com = Other"
ACCOUNT_FULL=label' ACCOUNT_FULL=label)"
}
test_alias_org_pattern() {
  assert_eq "Work" "$(_a "$ORG" 'ACCOUNT_ALIASES="org:Acme* = Work"
ACCOUNT_FULL=label')"
  assert_eq "me@acme.com · Acme Corp" "$(_a "$ORG" 'ACCOUNT_ALIASES="org:Nope* = Work"')"
}
test_alias_emoji_label_lends_icon() {
  assert_eq "🏠" "$(_a "$PERS" 'ACCOUNT_ALIASES="me@gmail.com = 🏠 Home"')"
}
test_alias_hex_colour_and_comments() {
  _a_setup
  local conf='ACCOUNT_ALIASES="
  # a comment
  me@acme.com = Work | #268bd2   # trailing
"
ACCOUNT_FULL=label'
  assert_eq "Work" "$(_a "$EM" "$conf")"
  local out
  out=$(env -i PATH="$PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" ACCOUNT_FILE="$H/claude.json" \
    USER=user HOSTNAME=host.example COLUMNS=300 LC_ALL=C "$TEST_BASH" "$ROOT/statusline-command.sh" <<<'{"session_id":"s1"}')
  assert_eq $'\e[38;2;38;139;210mWork\e[00m' "$out"
}
test_api_key_fallback() {
  assert_eq "api key" "$(_a '{}' "" ANTHROPIC_API_KEY=sk-x)"
  assert_eq "" "$(_a '{}' "")"
  assert_eq "" "$(_a 'not json' "")"
}
test_compact_truncation() {
  local j='{"oauthAccount":{"emailAddress":"averylongusername@acme.com"}}'
  A_COLS=10 assert_eq "averylo…" "$(A_COLS=10 _a "$j" "ACCOUNT_MAX=8")"
  assert_eq "averylongusername@acme.com" "$(A_COLS=10 _a "$j" "ACCOUNT_COMPACT=email
ACCOUNT_MAX=40")"
}
test_project_schema() {
  local out
  out=$(env -i PATH="$PATH" ROOT="$ROOT" LC_ALL=C "$TEST_BASH" -c '
    . "$ROOT/statusline-command.sh"
    for k in ACCOUNT_FULL ACCOUNT_COMPACT ACCOUNT_MAX ACCOUNT_ALIASES ACCOUNT_FILE COLOR_ACCOUNT; do
      _schema_lookup $k && printf "%s=%s " "$k" "$SCHEMA_PROJECT"
    done' </dev/null)
  assert_eq "ACCOUNT_FULL=1 ACCOUNT_COMPACT=1 ACCOUNT_MAX=1 ACCOUNT_ALIASES=0 ACCOUNT_FILE=0 COLOR_ACCOUNT=1 " "$out"
}
test_cache_hit_uses_no_jq() {
  [ -n "${H:-}" ] || _a_setup
  local real; real=$(command -v jq)
  cat >"$H/bin/jq" <<WRAP
#!/bin/sh
case "\$*" in *oauthAccount*) echo x >>"$H/jq.log" ;; esac
exec "$real" "\$@"
WRAP
  chmod +x "$H/bin/jq"
  : >"$H/jq.log"
  A_PATH="$H/bin:$PATH"
  _a "$ORG" "" >/dev/null
  sleep 1   # the cache must be strictly newer than the file
  : >"$H/jq.log"
  _a "$ORG" "" >/dev/null   # same json rewritten: miss, writes the cache
  sleep 1
  : >"$H/jq.log"
  local out; out=$(env -i PATH="$A_PATH" HOME="$H/home" CLAUDE_LENS_DIR="$H/lens" ACCOUNT_FILE="$H/claude.json" \
    USER=user HOSTNAME=host.example NO_COLOR=1 COLUMNS=300 LC_ALL=C "$TEST_BASH" "$ROOT/statusline-command.sh" <<<'{"session_id":"s1"}')
  assert_eq "me@acme.com · Acme Corp" "$out"
  assert_eq "0" "$(wc -l <"$H/jq.log" | tr -d ' ')"
  # a changed file is re-read
  sleep 1
  _a '{"oauthAccount":{"emailAddress":"new@acme.com"}}' "" | grep -q 'new@acme.com' || fail "stale cache"
  A_PATH=""
}
