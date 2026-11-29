# Tests

Zero-dependency bash tests. Needs `bash`, `jq` and `git`.

```sh
bash tests/run.sh                    # everything
bash tests/run.sh git-               # only tests whose name contains "git-"
bash tests/run.sh --suite golden     # or: --suite unit, --suite installer
TEST_BASH=/bin/bash bash tests/run.sh   # run the script under another bash
bash tests/run.sh --bash /bin/bash
bash tests/bashisms.sh               # bash 3.2 / BSD lint (also run in CI)
```

The runner prints `BASH_VERSION`, one line per test (`ok`, `FAIL`, `xfail`,
`XPASS`, `skip`) and a summary, and exits non-zero on any FAIL or XPASS.

## Golden cases

`tests/golden/<name>/` holds one scenario. Files:

| File | Meaning |
|---|---|
| `payload.json` or `payload.ref` | stdin for the script; `.ref` names a file in `tests/fixtures/payloads/`. `@HOME@` and `@REPO@` are replaced at run time. |
| `conf` | becomes `~/.claude/statusline.conf` (sourced by the script) |
| `case.env` | `KEY=VALUE` lines added to the environment |
| `lens-state.json` or `lens-state.ref` | hook state, stored under the payload's `session_id` (refs live in `tests/fixtures/lens/`) |
| `home/` | copied over `$HOME` (e.g. `home/.claude/tasks.json`) |
| `expected.plain` | output with `NO_COLOR=1` |
| `expected.ansi` | output with colour, ESC written as literal `\e` |
| `xfail` | marker for a known bug; first line is the reason |

Special `case.env` keys: `COLUMNS` (width, also fed to the `tput` stub),
`LOCALE` (`utf8` default, `C`, or a name such as `de_DE.UTF-8`; the case is
skipped if the locale is not installed), `GIT_FIXTURE`
(`clean|dirty|untracked|detached|branch`, builds a repo at `@REPO@`),
`FAKE_NOW` (epoch for the `date` stub, default `1700000000`).
Anything else (`NO_EMOJI=1`, `NO_COLOR=1`, ...) is passed to the script.

Each case runs twice, colour on and `NO_COLOR=1`. It fails if the output
differs, the exit status is not 0, or anything is written to stderr.

### Adding a case

1. `mkdir tests/golden/my-case` and add `payload.ref` (or `payload.json`),
   `conf` and `case.env`.
2. `bash tests/run.sh --update my-case` writes `expected.plain` and
   `expected.ansi` from the current output.
3. Read both files. `--update` records what the script does, not what is right.
4. Commit the case with its expected files.

`--update` rewrites expected files of every selected case except those with an
`xfail` marker.

### Known bugs (xfail)

Write the *correct* output by hand (or generate it from a variant of the case
that avoids the bug), add an `xfail` file with the reason, and keep CI green.
When the bug is fixed the case reports `XPASS` and fails the run: delete the
marker.

### Cases that characterise odd output

Some goldens (huge numbers, malformed payload, `MODULES=""`, C-locale
truncation) record what v1.0 does today, not what is ideal. They guard against
accidental change; a deliberate behaviour change updates them in the same PR.

## Unit tests

`tests/unit/test_*.sh` define `test_*` functions. Each runs in its own process
with `tests/lib/assert.sh` loaded (`assert_eq`, `assert_ne`, `assert_contains`,
`assert_not_contains`, `assert_empty`, `assert_status`, `fail`). `ROOT` and
`TEST_BASH` are exported. `tests/unit/test_runner.sh` tests the harness itself.

## Installer tests

`tests/installer/test_*.sh` use the same `test_*` function convention (and
`assert.sh`) as the unit tests and run as the `installer` suite. They install
into a temp `--claude-dir` with a temp `HOME`, using settings files from
`tests/fixtures/settings/`; the real `~/.claude` is never touched.

## Bash 3.2 rules for test code

No associative arrays, `mapfile`, `${x,,}`, `[[ -v ]]`, negative indices; no
GNU-only flags (`sed -i`, `stat -c`, `date -d`, `readlink -f`); create temp
dirs with `mktemp -d "${TMPDIR:-/tmp}/lens.XXXXXX"`.
`tests/bashisms.sh` enforces the list; `tests/bashisms.allow` lists
temporary exceptions in v1.0 code.
