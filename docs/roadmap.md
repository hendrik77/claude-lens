# claude-lens: plan for v1.1 to v1.4

> Status: **approved 2026-11-29; v1.1.0–v1.4.0 implemented.** All six open questions in section 7 were answered with the recommended option.

## Review notes (lead)

- Agreed: no v2.0 this cycle. Every change is additive or opt-in; the only visible default change (git ↑/↓) is covered by the compatibility policy in ADR-0005 and can be switched off.
- T1 is the riskiest task (compat fixes + speed refactor in one go). It stays one task, but the byte-exact T0 goldens are the safety net: T1 may not change any golden except documented xfails. If the reviewer finds the diff too large, it gets split into T1a (compat, test hooks, `main()`) and T1b (speed).
- The installer (T2) must never write a `settings.json` it can't round-trip; the invalid-JSON and idempotency tests are release blockers.
- T5 security tests (command-substitution canary, escape stripping) are release blockers for v1.2.
- Wave 2 runs at most 3 builders at a time to keep merges in `statusline-command.sh` manageable: v1.2 group first, then v1.3, then v1.4.
- Tags: this environment can't push tags, so each release ends with the tag created locally and the push command handed to Hendrik (or a GitHub release created from the merged commit).

I read every file in `/home/user/claude-lens` (tag `v1.0` = HEAD). I ran the script with sample payloads (read-only) to time it and check its output. Online docs were not reachable from here, so the payload facts below come from the field list in the repo's `modules.md`, which says it was checked against a live 2.1.332 payload.

Headline: **none of the 9 features needs to break anything if designed as below**, so the plan is v1.1 to v1.4 with no v2.0 this cycle.

---

## 1. Findings about the current code

### Structure
- **Runtime is two files.**
  - `statusline-command.sh` (672 lines) holds everything: config, payload parsing, themes, 24 modules, layout.
  - `lens-hook.sh` (104 lines) folds hook events into `~/.claude/lens/<session>.json`.
  - `hooks.json` is the hook wiring.
- **Install today is manual:** `cp` the files, then paste a jq one-liner from SKILL.md to merge `hooks.json`.
- **No tests, CI, CHANGELOG, version string or CLI entry point.**
- **Module contract:** functions `render_<name>_full` / `render_<name>_compact` print to stdout. `assemble()` runs `$(render_${mod}_${mode})` for each word in `$MODULES` (filtered by `^[a-z_]+$`). README tells users to add modules by editing the script, so an upgrade overwrites their edits. The installer must handle this (T2).

### Config loading (line 3)
- The config is loaded with `source ~/.claude/statusline.conf`, at the very top, before stdin is read. **It is executed as bash** on every redraw.
- Defaults are applied after the source with `${X:-default}`, so an empty value means "use the default".
- `COLOR_<ROLE>` is different: `declare -p` decides "set, even to an empty string" versus "fall back to the theme".
- The payload is read later by `eval` of `jq @sh` output into fixed names (`CWD`, `MODEL`, `VERSION`, `SESSION`, `COST_USD`, …). Because the payload comes after the config, those names already beat anything the config sets.
- **Consequences:**
  - Per-project config cannot use `source` (that would run code from any repo you open).
  - The project file has to be read after the payload, because `workspace.project_dir` is only known then.
  - The user's global config can keep being sourced in the same place. Changing that would break configs that use bash logic, which is exactly what makes a change a v2.0 change.

### Bash 3.2 / macOS findings
I found **none** of the obvious bash-4 constructs: no `declare -A`, `mapfile`/`readarray`, `${x,,}`/`${x^^}`, `[[ -v ]]`, `local -n`, `|&`, `&>>`, `;;&`, `${x@Q}`, `$EPOCHSECONDS`, `printf '%(…)T'`, `coproc`, `wait -n` or negative array indices. `printf -v`, `+=`, `${!var}`, `<<<`, `< <(…)`, `$'\xHH'` and `16#` all exist in 3.2.

Real risks that CI must confirm:

1. **Regex with `;` and `(` written directly in `[[ ]]`** (line 129: `[[ "$word" =~ ^[0-9]+(;[0-9]+)*$ ]]`). How bash parses `=~` changed across 3.1, 3.2 and 4.x, and an unquoted `;` is a metacharacter. Fix pattern: `re='^[0-9]+(;[0-9]+)*$'; [[ $word =~ $re ]]`. Apply it to every `=~` in both scripts.
2. **`${CWD/#$HOME/\~}`** (lines 222, 224, 628). How a backslash-tilde in the replacement is handled differs between bash 3.2, 4.x and 5.2 (`patsub_replacement`). Replace with an explicit prefix test plus `"~${CWD#"$HOME"}"`.
3. **Locale and decimals.**
   - `printf '~$%.2f' "$COST_USD"` (lines 353–354) parses the number using the user's locale. Under a comma-decimal locale (e.g. `de_DE.UTF-8`, which macOS ships) `1.68` is likely to fail or print `1,68`.
   - macOS awk also honours `LC_NUMERIC` in `printf`.
   - **Fix:** no float maths in bash or awk. Normalise numbers inside the jq call that already runs (for example `COST_X100 = (.cost.total_cost_usd*100+0.5|floor)`) and format with integer bash arithmetic.
   - This also covers jq printing tiny numbers in exponent form (`1e-05`), which breaks `printf` and awk.
4. **Character counting depends on the locale.** If Claude Code runs the script with `LANG` unset (C locale), `${#LINE_PLAIN}` counts bytes, so the line compacts too early. `${SESSION_NAME:0:n}` and `${detail:0:max-1}` can also cut a UTF-8 character in half. Emoji count as 1 but take 2 columns (already noted in the docs). Tests must run in both a C and a UTF-8 locale.
5. **Payload numbers are pasted into awk programs** (`awk "BEGIN {printf …, $CONTEXT_PCT}"`, 11 call sites). A non-numeric value gives an awk syntax error, and in principle it is code injection. This goes away with fix 3.
6. **BSD userland is fine today** (`hostname -s`, `find -delete`, the `sed` used, `cut`). Traps the new code must avoid:
   - `stat -c` / `-f`
   - `date -d` / `-r`
   - `sed -i`
   - `readlink -f`
   - `install -D`
   - `timeout`
7. **jq version.** `test(…; "i")`, `gsub` and `--argjson` need jq ≥ 1.5. Feature 9 needs `strflocaltime`, which needs jq ≥ 1.6. macOS 15+ ships `/usr/bin/jq` 1.7.

### Other bugs and fragile spots
- `SECOND_LINE_BREAK` splits by position in the `MODULES` word list, not by modules that actually rendered. Hidden or unknown modules shift the split, and line 1 or line 2 can come out empty. A non-numeric value makes `[[ -gt ]]` write an error to stderr.
- The SKILL.md hook merge removes **whole matcher groups** containing `lens-hook.sh`. A user hook in the same group is deleted with it. The installer should remove individual hook entries instead.
- `lens-hook.sh` read-modify-writes the state file without a lock. Parallel tool calls can lose an update. This is acceptable for display state but not for counting (feature 9 appends instead).
- `git status --porcelain | head -1` still makes git scan the whole worktree, and it takes the optional index lock. It should use `--no-optional-locks`.

### Performance (measured: Linux, bash 5.2, small repo, no config)
| Case | Time per render |
|---|---|
| 3 default modules | ~21 ms |
| 14 modules, wide terminal | ~42 ms |
| Same 14 modules, narrow (`SECOND_LINE_BREAK`): assembles full, then compact, then compact again for each line | ~115 ms |

There are 89 `$(…)` sites. Per render that is a subshell per module, plus subshells for `paint`/`icon`/`glyph`, about 11 awk calls, 2 git calls, `whoami`, `hostname`, 2–3 `sed`, `tput`, `date` and 2 jq. macOS forks are roughly 2–3× slower, and git in a big repo dominates.

Cheap wins:
- Render each module once per mode and reuse the results for the two-line layout.
- Use `$USER` and `${HOSTNAME%%.*}` instead of forks.
- Strip colour codes in pure bash (`extglob`, available in 3.2).
- Remove awk.
- Cache git.

Target: under 15 forks per typical render.

### What the payload really offers (feature 4)
- **Cost:** `.cost.total_cost_usd` is present for everyone. It is a client-side estimate, **per session and cumulative**. For Pro/Max subscribers it is a notional "API-equivalent" amount, not a bill.
- **Also present:** `total_duration_ms`, `total_api_duration_ms`, lines added/removed.
- **Rate limits:** `.rate_limits.five_hour` and `.rate_limits.seven_day`, each with `used_percentage` and `resets_at` (epoch). v1.0 already reads `used_percentage`.
  - They are realistically present only for Claude.ai subscription logins. They can be missing until the first API response of a session.
  - They are missing for API-key, Bedrock and Vertex users.
- **No daily or monthly spend is available anywhere.**
- **Fallback:**
  - Rate-limit parts hide when absent.
  - API-key users get a per-session cost with configurable warning thresholds.
  - "Cost today / this week" only becomes possible from our own stats log (feature 9). That is a later add-on, not part of the core of feature 4.
- Hooks never receive cost, so the status line must leave a cost snapshot for the stats hook (see T9).

---

## 2. Release sequence

| Release | Contents | Why minor |
|---|---|---|
| **v1.1.0 Foundation** | T0 harness + CI, T1 core refactor (bash-3.2/BSD/locale fixes, speed, test hooks, config pipeline skeleton, version string), T2 installer + `claude-lens` dispatcher | Existing config, settings and output keep working. Fixes and speed. The installer is a new optional entry point and writes the same settings users already hand-wrote. |
| **v1.2.0 Configuration** | T3 presets, T4 preview, T5 per-project config (opt-in) | No `PRESET` means identical behaviour. Project config is off by default, so existing setups are unchanged. Precedence order is defaults < preset < global < project. |
| **v1.3.0 Modules** | T6 git (cache, ahead/behind), T7 cost/rate-limit thresholds and `usage` module, T8 contextual visibility and `alerts`/`cache` modules | New keys default to v1.0 behaviour. The only visible change: `git` shows ↑/↓ when ahead or behind (under **Changed**; `GIT_AHEAD_BEHIND=0` restores v1.0). |
| **v1.4.0 Stats** | T9 stats JSONL + `claude-lens stats`, then T9b (cost today / budget in `usage`) | Opt-in. Adds a hook event (`SessionEnd`), which existing installs only get by re-running the installer. |

Versions are cut when a group is merged. Development of v1.2 and v1.3 tasks overlaps (see the parallelism section).

**Possible breaking changes for a later v2.0** (not in this cycle):
- Reading the global config with the safe parser instead of sourcing it.
- Dropping the `~/.claude/tasks.json` fallback.
- Changing `rate_limit`'s default of 2 decimals.
- Moving install paths away from `~/.claude/statusline-command.sh`.

**Is the config-loading refactor breaking?** No:
- The global config is still sourced, still before the payload, with the same `:-` and `declare -p` rules.
- The project config is parsed after the payload and only for allowlisted keys, so it cannot overwrite payload variables.
- One edge change, listed under Changed: because `source` now runs inside `main()` after the functions are defined, a `render_*` function defined in the config overrides a built-in one. In v1.0 the built-in won. This becomes the supported way to add custom modules that survive upgrades.

---

## 3. Shared rules for all tasks

- **One runtime file stays one file** (ADR-0002). To keep merges in parallel worktrees easy, T1 adds marked, append-only regions in `statusline-command.sh`:
  - payload field list (jq lines)
  - `COLOR_ROLES`
  - `CONF_SCHEMA` (key, type, allowed in project file)
  - one module section per feature
  - preset region
  - project-config region

  Each task edits only its own regions and appends to the shared lists.
- **Test hooks** (env, from T1):

  | Variable | Purpose |
  |---|---|
  | `CLAUDE_LENS_CONF` | global config path, default `~/.claude/statusline.conf` |
  | `CLAUDE_LENS_WIDTH` | forces width, beats `tput` |
  | `CLAUDE_LENS_NOW` | epoch override |
  | `CLAUDE_LENS_DIR` | existing |
  | `CLAUDE_LENS_CACHE` | default `$LENS_DIR/cache` |

  Library guard so tests and preview can source the script: `[[ "${BASH_SOURCE[0]}" == "$0" ]] && main "$@"`.
- **File ownership:**
  - Each task owns its `tests/golden/<feature>-*`, `tests/unit/test_<feature>.sh` and its section in `modules.md`.
  - **CHANGELOG.md, the README module table and the version bump belong to the release/integrator step only.** Tasks put a "Changelog entry" paragraph in their PR description.
- **Every task:** TDD (failing golden or unit test first), shellcheck clean, passes `tests/bashisms.sh`, green on bash 3.2 (macOS) and bash 5 (Linux).
- **Minimum platform** (ADR-0003): bash 3.2.57, BSD or GNU userland, jq ≥ 1.6, git ≥ 2.11 (`--porcelain=v2`).

---

## 4. Task breakdown

### T0 — Test harness and CI (Wave 0, must go first)
**Files (new):**
- `tests/run.sh`, `tests/lib/assert.sh`, `tests/lib/golden.sh`
- `tests/stubs/{whoami,hostname,tput,date}`
- `tests/fixtures/payloads/*.json`: full subscriber, API-key user (no `rate_limits`), minimal `{}`, malformed, huge numbers, unicode/emoji session name, exponent cost `1e-05`
- `tests/fixtures/lens/*.json` (hook state)
- `tests/golden/<case>/`
- `tests/bashisms.sh`
- `.github/workflows/ci.yml`
- `docs/adr/0001-record-architecture-decisions.md`, `docs/adr/0006-zero-dependency-test-harness.md`

**Framework:** a plain bash runner (no bats). It runs on bash 3.2 itself, needs no submodules, and fits the bash + jq approach. About 150–200 lines.

**Runner interface:** `tests/run.sh [--update] [--bash PATH] [FILTER]`
- `TEST_BASH` defaults to `bash`.
- The script under test is always invoked as `"$TEST_BASH" statusline-command.sh`. Never through the shebang: on macOS runners `/usr/bin/env bash` may find Homebrew bash 5.
- Prints `$BASH_VERSION`. Exits non-zero on failure.

**Golden case layout:** `tests/golden/<name>/`
- `payload.json` (or `payload.ref` naming a fixture)
- optional `conf`, `case.env` (KEY=VAL lines: `CLAUDE_LENS_WIDTH`/`COLUMNS`, `NO_EMOJI`, `THEME`, `LC_ALL`…), `lens-state.json`
- `expected.plain` and `expected.ansi`

Each case runs twice, with colour on and with `NO_COLOR=1`. `expected.ansi` stores ESC as the literal text `\e`, using a portable `sed "s/$ESC/\\\\e/g"` (not `cat -v`, which mangles UTF-8 differently on BSD and GNU). An `xfail` marker file records known v1.0 bugs (for example the comma-locale case) so CI is green and T1 can turn them into passes.

**Determinism** without touching the script in T0:
- `HOME=$tmp` (controls the config)
- `CLAUDE_LENS_DIR`
- PATH stubs: `whoami`→`user`, `hostname -s`→`host`, `tput`→exit 1, `date +%s`→`$FAKE_NOW`, otherwise call the real date
- `TZ=UTC`
- Locale: first available of `C.UTF-8` / `en_US.UTF-8`, plus explicit `LC_ALL=C` cases and a `de_DE.UTF-8` case where it exists
- Git fixtures built at test time (`git init`, `git symbolic-ref HEAD refs/heads/main`, `GIT_AUTHOR_*`/`GIT_COMMITTER_*` env)

**Unit tests:** `tests/unit/test_*.sh` define `test_*` functions. The runner finds them via `declare -F` in a subshell. They are usable once T1 adds the library guard.

**`tests/bashisms.sh`:** a grep blocklist covering:
- `declare -A`, `mapfile`, `readarray`, `,,`, `^^`
- `[[ -v`, `local -n`, `declare -n`, `|&`, `&>>`, `;;&`, `@Q`
- `EPOCHSECONDS`, `%(…)T`, `coproc`, `wait -n`, `[-1]`
- GNU-only flags: `stat -c`, `date -d`, `sed -i`, `readlink -f`, `install -D`
- an unquoted `=~` regex containing `(`, `|` or `;`

**CI (`ci.yml`):**
- `lint` (ubuntu-latest): `shellcheck -s bash` on all `*.sh`, `bin/*`, `install.sh`; `tests/bashisms.sh`.
- `test-bash5` (ubuntu-latest).
- `test-bash32` (macos-latest): `TEST_BASH=/bin/bash`; assert `BASH_VERSINFO[0] == 3`; real BSD userland; jq is preinstalled (`brew install jq` if not).
- Optional `test-bash32-container`: `bash:3.2` Docker image + `apk add jq git`. Fast local and Linux check, with BusyBox utilities as extra coverage.
- `perf` job (not required to pass): `tests/perf.sh` compares ms per render against `git show v1.0:statusline-command.sh`.

**Coverage target (characterisation of v1.0):**
- all 24 modules, full and compact
- widths 200, 80, 40, and two-line mode
- all 4 themes, `NO_COLOR`, `NO_EMOJI`, `ICONS=nerd`, `COLOR_*` overrides including `""`
- hook-state modules
- missing or malformed payload: must print an empty or partial line, exit 0, no stderr noise

**Acceptance:**
- CI green on both shells.
- Golden output exactly matches what v1.0 prints today, with deviations only as documented xfails.
- Any bash-3.2 failures found are listed as xfails with an issue each.

**Parallel:** nothing else starts until T0 is merged.

### T1 — Core refactor: compatibility, speed, test hooks, config pipeline (v1.1; after T0; parallel with T2)
**Files:**
- `statusline-command.sh`
- `lens-hook.sh` (regex/locale fixes, `CLAUDE_LENS_NOW`)
- `tests/unit/test_core.sh`
- `docs/adr/0002-single-file-runtime.md`, `docs/adr/0003-platform-baseline.md`, `docs/adr/0005-compatibility-policy.md`

**Changes:**
- **`main()` + library guard**, with this pipeline: `lens_load_global` (`source "${CLAUDE_LENS_CONF:-$HOME/.claude/statusline.conf}"`, unchanged meaning) → read payload → `lens_load_project` (no-op stub) → `lens_apply_preset` (stub) → `lens_apply_defaults` → theme → colours.
- **`_def KEY VALUE`** sets a key only if it is empty or unset. `COLOR_*` uses "only if not declared". The preset and defaults steps use it.
- **Numbers normalised in the existing jq call.** Add `CONTEXT_PCT_I`, `RATE_5H_X100`, `RATE_7D_X100`, `COST_X100`, `TOKENS_*` as integers. Keep the original variables for compatibility. Remove all awk. Add `_fmt_fixed X100 DECIMALS` → `REPLY`.
- **The four fixes:** `=~` regexes in variables, tilde replacement, locale, UTF-8 safety. For truncation use `${#}` only after confirming a UTF-8 locale; otherwise skip the ellipsis truncation logic.
- **Speed:**
  - render each module once per mode into arrays
  - two-line split by modules that rendered, not by position in `MODULES`
  - no subshells for `icon`/`glyph`/`paint` (write to `REPLY`)
  - `$USER`/`$HOSTNAME`
  - pure-bash colour stripping
  - `CLAUDE_LENS_WIDTH` before `tput`
- **`CONF_SCHEMA` table** for all existing keys: `KEY|type|project_ok`. Types: `modules`, `enum:a,b`, `int`, `decimal`, `color`, `text`, `bool`.
- **`CLAUDE_LENS_VERSION=1.1.0`.**
- **Marked append-only regions** (section 3).

**Interface** (for later tasks):
- the pipeline function names
- `_def`
- `CONF_SCHEMA`
- the `_X100` variables
- `REPLY`-returning helpers `_fmt_fixed`, `_fmt_dur`, `_bar_level`, `_bar_chars`
- all env test hooks

**Tests:**
- every T0 golden unchanged (byte-exact)
- xfails turned into passes: comma locale, exponent cost, C locale
- unit tests for `_fmt_fixed`, `_def`, two-line split with hidden modules
- `NO_COLOR` set in the config still works

**Acceptance:**
- ≥ 2× faster than v1.0 in the perf job on both OSes
- no awk calls left
- bashisms check clean

### T2 — Installer + CLI dispatcher (v1.1; after T0; parallel with T1)
**Files:**
- `install.sh`
- `bin/claude-lens` (git-style dispatcher: `claude-lens <cmd>` runs `claude-lens-<cmd>` from the same directory; built-ins `version`, `help`)
- `tests/installer/test_install.sh`, `tests/fixtures/settings/*.json`
- README and SKILL.md "Setup" sections (replace the manual steps and the jq one-liner)
- `docs/adr/0009-settings-merge.md`

**Interface:** `./install.sh [--dry-run] [--uninstall [--purge]] [--claude-dir DIR] [--no-hooks] [--refresh-interval N] [--force] [-y]`
- Exit codes: 0 ok, 1 error, 2 usage.
- T3 adds `--preset NAME`; T9 adds `--stats` / `--no-stats`.

**Behaviour:**
- **Pre-checks:** jq ≥ 1.6, bash. `settings.json` must be valid JSON (`jq -e .`), otherwise abort with no changes. Create `{}` if it is missing.
- **Copies:**
  - `statusline-command.sh` and `lens-hook.sh` to `$CLAUDE_DIR/` (same paths as today, so existing `settings.json` entries keep working)
  - `bin/claude-lens*` and `examples/` to `$CLAUDE_DIR/claude-lens/`
  - Use `cp` + `chmod` (no `install -D`).
  - If an installed script differs from the new one, save `*.bak-<timestamp>` and warn that local edits should move to `render_*` functions in the config.
- **Settings merge** (jq):
  - Remove only individual hook entries whose `command` contains `lens-hook.sh`; drop matcher groups and event arrays that end up empty; then append from `hooks.json`.
  - Rewrite the `~/.claude/` path prefix when `--claude-dir` differs.
  - `statusLine`: set it when it is absent or already ours (command contains `statusline-command.sh`), keeping our existing `refreshInterval` and `padding`. A different status line is left alone with a warning unless `--force`; in that case the old block is saved to `$CLAUDE_DIR/claude-lens/previous-statusline.json`.
- **Write:** back up to `settings.json.bak-claude-lens-<timestamp>` **only if the content changes**. Write to a temp file in the same directory, then `mv`.
- **Starter config:** written only if none exists (`cp -n` semantics). From T3 on it uses a preset.
- **`--dry-run`:** prints the planned actions plus `diff -u` of `jq -S` before and after; touches nothing.
- **`--uninstall`:**
  - Remove our hooks, then either remove our `statusLine` or restore `previous-statusline.json`.
  - Remove the scripts and `claude-lens/`.
  - Keep the config and `~/.claude/lens/` unless `--purge`.
  - Back up first.

**Tests** (all in a temp `--claude-dir`, run on 3.2 and 5):
- fresh install
- second run gives a byte-identical `settings.json` and no new backup (idempotent)
- user hooks in the same matcher group as ours are kept
- other top-level keys kept
- invalid JSON aborts with no changes
- dry-run makes zero file changes (checksum of the tree before and after)
- a different `statusLine` is respected; `--force` replaces it and uninstall restores it
- an existing config is not overwritten
- uninstall, then `jq -S` equals the original
- upgrade backs up a modified script
- a path with spaces in `--claude-dir`

### T3 — Presets (v1.2; after T1)
**Files:**
- `statusline-command.sh` preset region (`_preset_minimal`, `_preset_coder`, `_preset_power_user`, the body of `lens_apply_preset`) and `MODULES_ADD`/`MODULES_REMOVE` handling in `lens_apply_defaults`
- `CONF_SCHEMA` additions
- `statusline.conf.example`
- `install.sh --preset` (small edit after T2 is merged)
- `tests/golden/preset-*`, `tests/unit/test_presets.sh`
- `modules.md` Presets section

**Interface:**
- `PRESET=minimal|coder|power-user` (`power_user` alias). Unknown or empty means no preset, which is v1.0 behaviour.
- **Layering:** a preset value applies only where the global or project config left the key empty or unset (`_def`). `COLOR_*` applies only if not declared.
- `MODULES_ADD` (appended) and `MODULES_REMOVE` apply to whichever `MODULES` won.
- **Initial contents:**

  | Preset | Settings |
  |---|---|
  | minimal | `MODULES="workspace model context_bar"` |
  | coder | `MODULES="workspace git model context_bar cost lines last_tool"`, `TOKENS_COMPACT=percent` |
  | power-user | `MODULES="workspace git model context_bar cost rate_limit duration lines badges tasks last_tool last_turn waiting compaction permission"`, `SECOND_LINE_BREAK=7`, `RATE_LIMIT_DECIMALS=0` once T7 has landed |

  ADR-0005 states that preset contents may change in minor releases.

**Tests:**
- no `PRESET` gives byte-identical T0 goldens
- each preset at widths 200, 80, 40
- user `MODULES` beats the preset
- `MODULES_REMOVE`/`MODULES_ADD`
- preset + `THEME`
- `COLOR_X=""` beats a preset colour

### T4 — Preview tool (v1.2; after T1 and T2's dispatcher)
**Files:**
- `bin/claude-lens-preview`
- `examples/payload.json`, `examples/lens-state.json`
- `tests/cli/test_preview.sh`, `tests/golden/preview-*`
- README "Preview" section

**Interface:** `claude-lens preview [--theme NAME|all] [--preset NAME|all] [--config FILE|none] [--payload FILE] [--width N[,N…]] [--modules "…"] [--no-color]`
- Defaults: `--theme all`, the user's config, `examples/payload.json` with `cwd`/`project_dir` set to `$PWD` via jq (so git shows real data), width 120.
- Output per variant: a dim header `── theme: solarized · width 120 ──` followed by the rendered line(s).

**Implementation:**
- `mktemp -d` with a cleanup `trap`.
- For each variant, a temp config = the user's config + appended `THEME=…`/`PRESET=…`/`MODULES=…` lines. The last assignment wins when sourced, so it previews "my config with theme X".
- Run `"$BASH" <script>` with `CLAUDE_LENS_CONF`, `CLAUDE_LENS_WIDTH`, `CLAUDE_LENS_NOW` and a temp `CLAUDE_LENS_DIR` holding the sample state under the sample session id.
- Find the script: a sibling in the repo (`../statusline-command.sh`), else `~/.claude/statusline-command.sh`.

**Tests:**
- golden output for `--config none --theme all --width 120,60` with colour on and off
- `--preset all`
- user config `COLOR_*` survives a theme switch
- no files written outside the temp directory (HOME snapshot before and after)
- a bad `--payload` gives a clear error and exit 1

### T5 — Per-project config with a safe parser (v1.2; after T1)
**Files:**
- `statusline-command.sh` project region (`lens_load_project`, `_conf_parse FILE`)
- `CONF_SCHEMA` `project_ok` flags
- `statusline.conf.example` (`PROJECT_CONFIG`)
- `tests/unit/test_conf_parser.sh`, `tests/golden/project-*`
- `docs/adr/0004-config-layering-and-trust.md`
- `modules.md` section

**Interface:**
- `PROJECT_CONFIG=0|1` in the **global** config only. Default 0 (see Open Question 1).
- Files: `<project>/.claude/statusline.conf`, then `<project>/.claude/statusline.local.conf` (local wins). `<project>` = `workspace.project_dir`, falling back to `cwd`.
- Precedence: built-in < preset < global < project < project-local.

**Parser** (pure bash, no forks, never evaluated):
- Read only regular files (`-f`; this rejects FIFOs and `/dev/zero`). At most 200 lines; strip CRLF.
- Line grammar: `^[[:space:]]*(export[[:space:]]+)?([A-Z][A-Z0-9_]*)=(.*)$`. Blank lines and `#` lines are skipped. Anything else is ignored.
- Values:
  - `"…"` keeps contents literally, with only `\"` and `\\` unescaped
  - `'…'` is literal
  - a bare value ends at ` #`
  - `$(…)`, backticks and `$VAR` stay literal text
- Strip control characters with `${v//[[:cntrl:]]/}`. This blocks terminal escape injection such as OSC 52 clipboard writes via `SEPARATOR`.
- Key must be in `CONF_SCHEMA` with `project_ok=1`. Never allowed: `PROJECT_CONFIG`, `CLAUDE_LENS_*`, `*_DIR`/`*_PATH`/`*_FILE`, `GIT_CACHE_*`, `STATS_*`.
- Type validation (modules `^[a-z_ ]*$`, enum, int, decimal, colour spec, text ≤ 32 characters). An invalid value is dropped.
- Assign with `printf -v`.

**Tests:**
- quoting and comment forms
- canary: `MODULES=$(touch $TMP/pwned)` and a backtick line create no file and stay literal
- `; rm` and multi-statement lines
- denied and unknown keys ignored
- a literal ESC byte in `SEPARATOR` is stripped
- `PROJECT_CONFIG=1` inside the project file is ignored
- off by default
- local file beats project file; project beats global; interaction with `PRESET` (whichever of T3/T5 merges second adds this test)
- missing file costs no fork
- 10k-line file is truncated and still fast

### T6 — Git module with cache (v1.3; after T1)
**Files:**
- `statusline-command.sh` git region (+ `COLOR_ROLES` `GIT_DIRTY` falling back to the `GIT` colour)
- `CONF_SCHEMA`
- `tests/unit/test_git.sh`, `tests/golden/git-*`
- `docs/adr/0007-git-status-cache.md`
- `modules.md`

**Data:** one call: `git --no-optional-locks -c core.fsmonitor=false -C "$CWD" status --porcelain=v2 --branch [-uno]`, plus `git rev-parse --absolute-git-dir` on a refresh. It parses:
- `branch.head`; detached HEAD shows the short sha from `branch.oid`
- `branch.ab +A -B`
- dirty = any entry line

**Settings:**

| Key | Default | Notes |
|---|---|---|
| `GIT_CACHE_TTL` | `5` | 0 disables |
| `GIT_UNTRACKED` | `1` | |
| `GIT_AHEAD_BEHIND` | `1` | |
| `GIT_DIRTY_SYMBOL` | `*` | |
| `GIT_AHEAD_SYMBOL` | `↑` | |
| `GIT_BEHIND_SYMBOL` | `↓` | |
| `GIT_BRANCH_MAX` | `24` | compact only |

Output: full `main* ↑2↓1`, compact `main*↑2↓1`. A clean repo that is in sync renders `main`, exactly as in v1.0.

**Cache:**
- File: `$CLAUDE_LENS_CACHE/git-<cksum of CWD>`. Line 1: `v1 <epoch> <gitdir>`. Line 2: tab-separated fields.
- Read with `read` (no fork).
- Valid when age < TTL **and not** (`$gitdir/index -nt cache` or `HEAD -nt` or `FETCH_HEAD -nt`). `-nt` is a builtin, so no `stat` portability problem.
- "Not a repo" results are cached too, so directories outside repos cost no git calls.
- Writes are atomic (temp file + `mv`). An unwritable cache directory falls back to uncached.
- The hook's 7-day cleanup only matches `*.json` at depth 1, so the cache is safe from it.
- A background refresh is out of scope (it would need careful handling of stdout).

**Tests:**
- fixture repos: clean, dirty, untracked-only (with and without `GIT_UNTRACKED`), ahead 2 / behind 1 against a local bare remote, detached, not a repo, linked worktree
- cache hit makes zero git calls (git wrapper that counts calls)
- TTL expiry via `CLAUDE_LENS_NOW`
- a commit invalidates the cache
- `fsmonitor` is not executed: a fixture with `core.fsmonitor` pointing to a canary script

### T7 — Cost and rate-limit usage (v1.3; after T1)
**Files:**
- `statusline-command.sh` cost, rate_limit and `usage` regions
- payload fields `RATE_5H_RESET`, `RATE_7D_RESET`
- `CONF_SCHEMA`
- `tests/golden/cost-*`, `rate-*`, `usage-*`, `tests/unit/test_usage.sh`
- `modules.md`

**Settings:**

| Key | Default | Notes |
|---|---|---|
| `COST_WARN`, `COST_CRIT` | unset | USD decimals; unset = plain `COST` colour as in v1.0; otherwise `OK`/`WARN`/`CRIT` colours |
| `RATE_WARN`, `RATE_CRIT` | `BAR_WARN`/`BAR_CRIT` | |
| `RATE_LIMIT_WINDOW` | `seven_day` | also `five_hour`, `both`, `max` (whichever is higher) |
| `RATE_LIMIT_RESET` | `0` | `1` shows a countdown `↻2h10m` from `resets_at` |
| `RATE_LIMIT_DECIMALS` | `2` | keeps v1.0's `51.00%` |

New module `usage`: compact `$1.68 · 5h 32% · wk 51%`, each part coloured by its own level and hidden if absent (API-key users see only cost).

**Tests:**
- subscriber payload vs API-key payload
- threshold edges (exactly at warn and crit)
- exponent cost
- comma locale
- `resets_at` in the past shows no negative countdown
- defaults byte-identical to v1.0

### T8 — Contextual visibility (v1.3; after T1; can run with T6 and T7)
**Files:**
- `statusline-command.sh`: visibility check in `assemble` (`_visible MOD` looks up `${MOD^^}_SHOW_AT` via an uppercase map; no `^^`, since that is bash 4), `_metric_<mod>` functions, and the `alerts` and `cache` modules
- payload fields: `.prompt_cache.warm`, `.prompt_cache.expires_at`, `.exceeds_200k_tokens`
- `CONF_SCHEMA`
- `tests/golden/ctx-*`, `tests/unit/test_contextual.sh`
- `modules.md`

**Settings:**
- **Show thresholds:** `CONTEXT_BAR_SHOW_AT`, `TOKENS_SHOW_AT` (%), `RATE_LIMIT_SHOW_AT` (%), `COST_SHOW_AT` (USD), `LAST_TURN_SHOW_AT` (seconds; applies only while working). Default 0 = always shown (v1.0).
- **`alerts` module:** shows only the items that have triggered, e.g. `ctx 85% · turn 4m · 5h 91% · cache 40s`, in `WARN`/`CRIT` colours. Its own thresholds:

  | Key | Default |
  |---|---|
  | `ALERT_CONTEXT` | `70` |
  | `ALERT_TURN_SECS` | `120` |
  | `ALERT_RATE` | `80` |
  | `ALERT_COST` | unset |
  | `ALERT_CACHE_SECS` | `60` |

  Its own thresholds keep it independent of T7.
- **`cache` module:** prompt-cache warm/cold and expiry countdown. Needs `refreshInterval`; document that.

**Tests:**
- below and above each threshold
- hook state working vs idle
- alerts with none triggered renders nothing (module hides and leaves no separator)
- time-based cases use `CLAUDE_LENS_NOW`

### T9 — Daily stats log + `claude-lens stats` (v1.4; after T1 and T2)
**Files:**
- `lens-hook.sh` (append a stats line)
- `hooks.json` (+`SessionEnd`)
- `statusline-command.sh` (stats-snapshot region)
- `bin/claude-lens-stats`
- `install.sh` (`--stats` / `--no-stats`)
- `tests/stats/*`, `tests/golden/stats-*`
- `docs/adr/0008-stats-log.md`
- README section

**Enable switch:** the directory `$LENS_DIR/stats/` exists. The hook and the status line check it with `-d`, so neither needs to parse the config. Turned on via `install.sh --stats` or `claude-lens stats --enable` / `--disable`.

**Cost snapshot:**
- When stats are on, the status line writes `$LENS_DIR/<sid>.cost` (`cost_x100 duration_ms lines_add lines_rm`).
- It only writes if the value changed: compare with a builtin `read`, write with a redirect. No fork, and it does not race the hook's state file.

**Log:**
- `stats/YYYY-MM-DD.jsonl` (local date, computed inside the **existing** jq call via `strflocaltime`). One jq run outputs both the new state and the stats line; the line is appended with a builtin `>>`. Records stay under 4 KB, so concurrent `O_APPEND` writes do not interleave.
- Schema v1: `{"v":1,"ts":…,"ev":"session_start|turn_start|turn_end|tool|tool_fail|compact|session_end","sid":"…","tool":"Bash","dur_s":12,"cost_x100":168,"src":"startup"}`. `turn_end` duration = now − `turn_started_at` from state.
- No prompt text and no tool inputs.
- Old files are pruned on `SessionStart` per `STATS_RETENTION_DAYS=90`.

**CLI:** `claude-lens stats [today|yesterday|week|month|YYYY-MM-DD] [--json]`
- Date ranges are computed in jq (`now - n*86400 | strflocaltime`), avoiding the GNU/BSD `date` differences.
- **Output:** sessions, turns, tool calls (top 5 tools), failures, compactions, active time (sum of turns), average and longest turn, cost.
- **Cost:** per session per day = last `cost_x100` of the day − last value from the previous day for the same session, so sessions that cross midnight are counted correctly.

**Tests:**
- scripted event sequences produce the expected JSONL
- disabled means no files at all
- 20 parallel hook calls produce 20 valid lines
- midnight-spanning session and two concurrent sessions in the summary golden
- retention pruning
- `--json` schema
- hook still exits 0 and prints nothing when the directory is unwritable

**T9b (after T7 and T9, small):** `usage` gains `COST_SCOPE=session|day` and `COST_DAILY_BUDGET` (warn and crit as % of the budget), read from a small `stats/today.sum` cache that the hook updates.

### Ordering and parallelism
```
Wave 0: T0
Wave 1: T1 ‖ T2                          → release v1.1.0
Wave 2: T3 ‖ T4 ‖ T5 ‖ T6 ‖ T7 ‖ T8 ‖ T9  (T4 and T9 also need T2's dispatcher)
        v1.2.0 = T3+T4+T5 merged; v1.3.0 = T6+T7+T8; v1.4.0 = T9 (+T9b)
```

**Conflict hot spots:**
- `statusline-command.sh` (T3, T5, T6, T7, T8, T9) is reduced to the append-only regions.
- `install.sh` (T3, T9 small flags) merges after T2.
- `statusline.conf.example` (T3, T5) needs a trivial rebase.

Merge into main one at a time with a rebase and full CI. Cross-feature tests (preset with project config, alerts with usage colours) are written by whichever task merges second.

**Release step (integrator):** CHANGELOG, README module table, `CLAUDE_LENS_VERSION`, SKILL.md, tag `vX.Y.0`, GitHub release notes copied from the CHANGELOG.

---

## 5. ADRs worth writing (`docs/adr/NNNN-*.md`, MADR-lite: Context / Decision / Consequences / Status)
- **0001** Record architecture decisions.
- **0002** Single-file runtime with append-only regions. A `src/` split with a build step was considered and rejected (risk of a stale build, harder manual installs).
- **0003** Platform baseline: bash 3.2 + BSD/GNU + jq ≥ 1.6 + git ≥ 2.11. The banned-construct list. No float maths in bash or awk (locale).
- **0004** Config layering and trust: global sourced (same trust as `~/.bashrc`), project safe-parsed + opt-in + allowlist + control-character stripping. Safe-parsing the global config is a candidate for v2.0.
- **0005** Compatibility and semver policy. **The contract:** config keys and their meaning, install paths and the `settings.json` command, the hook-state and stats schemas, and the CLI flags. **Not the contract:** rendered text gaining information, and preset contents. Breaking means v2.0, with a deprecation in a minor release first.
- **0006** Zero-dependency test runner and golden-file format (`\e` encoding, colour and no-colour runs, xfail).
- **0007** Git cache: TTL + `-nt` invalidation, caching "not a repo", fsmonitor and optional-locks hardening.
- **0008** Stats JSONL schema v1, opt-in by directory, local only, retention, cost snapshot from the status line.
- **0009** Installer merge strategy: identify our entries by command substring, remove per entry rather than per group, back up only when something changes, atomic write, uninstall restores the previous status line.

## 6. CHANGELOG format
[Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/) + SemVer.
- `## [Unreleased]` at the top. Then `## [1.1.0] - 2026-MM-DD` with sections in this order: Added, Changed, Deprecated, Removed, Fixed, Security.
- An optional **Upgrade notes** paragraph when users must act, e.g. "re-run `install.sh` to get the SessionEnd hook".
- A back-filled `## [1.0.0]` summarising the existing modules, themes and hook.
- Link references at the bottom (`[1.1.0]: https://github.com/<owner>/claude-lens/compare/v1.0...v1.1.0`).
- One line per user-visible change, naming the config key. Only the integrator edits the file.

---

## 7. Open questions for the product owner

1. **Should per-project config be on or off by default?** I recommend **off** (opt in with `PROJECT_CONFIG=1` in the global config). The safe parser removes code execution, but a repo could still hide the `permission`/`waiting` warnings or otherwise make your status line show misleading information. Off by default keeps v1.2 a pure addition.
2. **Should stats logging be on or off by default?** I recommend **opt-in** (`install.sh --stats`, or `claude-lens stats --enable`). It is local only and records no prompt text, but it writes a file on every tool call and records activity patterns. Users should choose that.
3. **What counts as a breaking change?** I recommend that config keys, install paths, schemas and CLI flags are the contract, while rendered output may gain information in minor releases (e.g. git ↑/↓ shown by default) and preset contents may change. This decides whether T6's default ahead/behind ships in v1.3 or behind a flag until v2.0.
4. **What should the installer do with a user-edited `statusline-command.sh`?** I recommend **back it up, overwrite it, and warn.** Document that custom modules belong as `render_*` functions in `statusline.conf`, which T1 makes able to override built-in modules. The alternative, refusing to upgrade without `--force`, leaves users stuck on old versions.
5. **Can the minimum platform be raised to jq ≥ 1.6 and git ≥ 2.11?** I recommend **yes**. The bash 3.2 / macOS floor stays. jq 1.6 is needed for `strflocaltime` in stats, and macOS 15+ ships 1.7. Older Macs need `brew install jq`, which they needed for v1.0 anyway.
6. **Should the `claude-lens` CLI go on PATH?** I recommend that the installer **does not change PATH or shell rc files by default**. It installs to `~/.claude/claude-lens/bin/claude-lens`, offers `--bin-dir ~/.local/bin` to add a symlink, and prints a hint.

### Critical Files for Implementation
- /home/user/claude-lens/statusline-command.sh
- /home/user/claude-lens/lens-hook.sh
- /home/user/claude-lens/hooks.json
- /home/user/claude-lens/statusline.conf.example
- /home/user/claude-lens/SKILL.md (its jq merge one-liner is the starting point for install.sh and should be replaced by it)

