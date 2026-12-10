# 4. Config layering and trust

- Status: accepted
- Date: 2026-11-29

## Context

The global config (`~/.claude/statusline.conf`) is bash, sourced like
`~/.bashrc`. That is fine: the user wrote it. A per-project config is
different. A repository you open in Claude Code can ship
`.claude/statusline.conf`, and sourcing it would run that repository's code
on every redraw, before you have decided to trust it. Even without code
execution a hostile file could print terminal escapes (OSC 52 writes to the
clipboard, title changes), point the script at other files, or hide the
`permission` and `waiting` warnings.

## Decision

- **Off by default.** Project config is read only when the global config sets
  `PROJECT_CONFIG=1`. The project file can never set it (or anything else on
  the denylist).
- **Project files are data, parsed, never executed.** `_conf_parse` is pure
  bash: no `source`, `eval`, `declare`, command substitution or forks. It
  reads a regular file (`-f`; FIFOs and devices are refused; symlinked files
  and a symlinked `.claude` directory are refused too), at most 200 lines of
  at most 1024 bytes, with CRLF stripped. A missing file costs nothing.
- **Line grammar:** `[export ]KEY=VALUE`, `KEY` matching `[A-Z][A-Z0-9_]*`.
  Blank lines, `#` lines and anything else are skipped. Values:
  `"..."` (only `\"` and `\\` are escapes), `'...'` (literal), or a bare
  value that ends at whitespace followed by `#`. `$(...)`, backticks and
  `$VAR` are literal text. After a closing quote only a comment may follow;
  otherwise the whole line is ignored (so `X="a"; rm y` does nothing).
- **Sanitising:** control characters (including ESC, BEL, tab) are removed
  from values. A value with any non-ASCII byte must be strictly valid UTF-8
  (no raw bytes 80..9F, no overlong forms, no surrogates, no C0/C1/F5..FF
  lead bytes) and must not contain a C1 control (U+0080..U+009F); otherwise
  the value is dropped. A line longer than 1024 bytes is skipped entirely,
  including its tail.
  The parser runs under `LC_ALL=C` so these are byte rules and do not depend
  on the user's locale.
- **Allowlist and types:** a key must be in `CONF_SCHEMA` with `project_ok=1`
  (`COLOR_<ROLE>` keys are allowed except the alarm colours). Each value must
  fit its type (modules `^[a-z_ ]*$`, enum, unsigned int, decimal, colour
  spec, text up to 32 bytes, bool); an invalid value is dropped, not
  repaired. Denied whatever the schema says: `PROJECT_CONFIG`,
  `CLAUDE_LENS_*`, `*_DIR`, `*_PATH`, `*_FILE`, `GIT_CACHE_*`, `STATS_*`, and
  `COLOR_PERMISSION`, `COLOR_WAITING`, `COLOR_OK`, `COLOR_WARN`, `COLOR_CRIT`.
  `BAR_WARN`, `BAR_CRIT`, `COST_WARN`, `COST_CRIT`, `RATE_WARN`, `RATE_CRIT`, every `*_SHOW_AT` and every `ALERT_*` are `project_ok=0` (raising or setting them hides warnings).
  Values are assigned with `printf -v`.
- **Layering:** built-in < preset < global < project < project-local.
  Implemented by call order: the global config is sourced first and
  `_def` fills only empty keys, so the project step assigns validated values
  directly (they beat global ones) and runs before `lens_apply_preset` and
  `lens_apply_defaults`, which fill only what is still empty. A project
  `MODULES` therefore also beats a preset.
- **Safety modules cannot be hidden.** A project `MODULES` is deduplicated
  (first occurrence wins) and capped at 32 entries; the global list is left
  alone, as in v1.0. After the defaults, `lens_project_protect` appends
  `permission` and `waiting` again if the user's own `MODULES` (before the
  project layer) had them and the project dropped them. It never adds a
  module the user did not have. Presets and `MODULES_REMOVE` (T3) must feed
  this check: a preset's list goes into `LENS_BASE_MODULES`.
- `<project>` is `workspace.project_dir`, else `cwd`; it must be absolute.

## Consequences

- Existing setups are unchanged (opt-in), and the global config keeps its
  v1.0 semantics (still sourced; moving it to this parser is a v2.0 topic).
- A repository can still change how the line looks, including removing
  `permission` or `waiting` through `MODULES` (`alerts` is protected like them, see `lens_project_protect`). This is accepted for the
  opt-in feature and documented; the alarm colours and bar thresholds are
  protected. Users who care keep `PROJECT_CONFIG` off.
- Unsupported project keys are silently ignored (no stderr: the status line
  must stay quiet); `claude-lens preview` can be used to see the result.
- Accepted risk: the file is checked with `-f` and then opened, so an
  attacker with write access to the repo could swap in a FIFO between the
  two (TOCTOU) and stall one redraw. Closing it would need a fork; the
  attacker already controls the repository.
- The symlink refusal also blocks legitimate dotfile-manager setups; they
  can set the options in the global config instead.
