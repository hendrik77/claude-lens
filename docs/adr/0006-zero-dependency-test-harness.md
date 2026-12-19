# 6. Zero-dependency test runner and golden-file format

- Status: accepted
- Date: 2026-11-29

## Context

The status line is a bash 3.2 + jq script that must render byte-for-byte the
same output across refactors, shells and platforms (Linux bash 5, macOS
bash 3.2). Test frameworks such as bats need installation, submodules or a
newer bash, and the project promises no dependencies beyond jq and git.

## Decision

- A plain bash runner, `tests/run.sh`, that itself runs on bash 3.2. The script
  under test is always started as `"$TEST_BASH" statusline-command.sh`, never
  through its shebang, so macOS runners cannot silently pick up Homebrew bash 5.
- Golden cases live in `tests/golden/<name>/` (payload, optional conf,
  `case.env`, hook state). Every case runs twice: colour on (`expected.ansi`)
  and `NO_COLOR=1` (`expected.plain`).
- In `expected.ansi` the ESC byte is stored as the literal text `\e`, produced
  with `sed`, not `cat -v` (which renders UTF-8 differently on BSD and GNU).
- Determinism comes from the environment, not from changing the script: `env -i`,
  `HOME` in a temp dir, `CLAUDE_LENS_DIR`, stub `whoami`/`hostname`/`tput`/`date`
  on `PATH`, `TZ=UTC`, a chosen locale, git repositories built at test time with
  fixed author and date.
- A case is also a failure when the script exits non-zero or writes to stderr.
- Known bugs are recorded with an `xfail` marker file (first line: reason). The
  case keeps the *correct* expected output, so CI stays green while the bug
  exists, and an unexpected pass (XPASS) fails the run to force removing the
  marker. `--update` never rewrites xfail cases.
- Unit tests are `tests/unit/test_*.sh` files with `test_*` functions found via
  `declare -F`; each runs in its own process with `tests/lib/assert.sh`.
- `tests/bashisms.sh` greps for constructs outside the platform baseline, with
  a short allowlist for known leftovers.

## Consequences

- No installation step; contributors run `bash tests/run.sh`.
- Golden diffs are readable in review, and refactors are provably
  output-neutral.
- The harness is custom code to maintain; its own behaviour is covered by
  `tests/unit/test_runner.sh`.
- Goldens encode the environment's decisions (stubs, locale); changing a stub
  changes every golden.
