# 3. Platform baseline

- Status: accepted
- Date: 2026-11-29

## Context

claude-lens runs on macOS (bash 3.2.57 in `/bin/bash`, BSD userland) and on
Linux (bash 4 and 5, GNU userland). Users also run it under whatever locale
their terminal uses, including comma-decimal locales such as `de_DE.UTF-8` and
the C locale when `LANG` is unset. v1.0 had bash 3.2 and locale risks: `=~`
with `;` or `(` written inline, `${x/#pat/\~}`, `printf '%.2f'` and awk
parsing numbers by locale, and `${#x}` counting bytes in the C locale.

## Decision

Minimum platform: bash 3.2, BSD or GNU userland, jq 1.6, git 2.11.

- Banned constructs (enforced by `tests/bashisms.sh`, patterns in
  `tests/bashisms.patterns`): associative arrays, `mapfile`/`readarray`,
  `${x,,}`/`${x^^}`, `[[ -v ]]`, namerefs, negative array indices,
  `declare -g`, `printf '%(...)T'`, `$EPOCHSECONDS`, `|&`, `&>>`, `;;&`,
  here-docs inside `$( )`, `sed -i`, `stat -c`, `date -d`, `readlink -f`,
  `install -D`, `grep -P`, `sort -V`, `xargs -r`, `find -printf`, `mktemp`
  without a template, and unquoted `=~` regexes that contain `(`, `|` or `;`.
- Regexes for `=~` live in variables (`re='^[0-9]+(;[0-9]+)*$'; [[ $x =~ $re ]]`).
- No float arithmetic in bash or awk, and no awk at all in the runtime. Numbers
  are normalised to integers inside the jq call that already parses the payload
  (`*_I` whole numbers, `*_X100` hundredths) and formatted with integer
  arithmetic (`_fmt_fixed`). This makes the output independent of `LC_NUMERIC`
  and of jq printing exponents such as `1e-05` or `3E+3`.
- Character counts and cuts must not depend on the locale: lengths go through
  `_vlen`, cuts through `_trunc`, which never split a UTF-8 character.
- Character ranges such as `[A-Za-z]` are avoided where a wrong match matters
  (ids that name files); the letters are spelled out.
- `$USER` and `$HOSTNAME` are used before `whoami` and `hostname`. Tests set
  them next to the `whoami` and `hostname` stubs.
- git is run with `GIT_OPTIONAL_LOCKS=0` (the same as `--no-optional-locks`,
  which needs git 2.15). Older git ignores the variable, so the 2.11 baseline
  holds.
- bash 3.2 is not available on the Linux dev machines; CI runs the whole test
  suite under `/bin/bash` on macOS.

## Consequences

- Contributors cannot use bash 4 conveniences, and reviews check the lint
  output.
- Rounding matches v1.0: jq rounds to nearest with ties to even (`rne`, the
  same as `printf '%.0f'`), and `_k` does the same for thousands. `_fmt_fixed`
  itself rounds half up when it has to drop digits from an integer.
- jq 1.6 is required (macOS 15 ships 1.7); older Macs need `brew install jq`.
