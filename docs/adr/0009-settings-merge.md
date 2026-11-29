# 9. Installer settings-merge strategy

- Status: accepted
- Date: 2026-11-29

## Context

`install.sh` edits `~/.claude/settings.json`, a file that belongs to the user
and to Claude Code, and that may hold the user's own hooks, a different status
line, and unrelated keys. The v1.0 manual jq one-liner removed whole hook
groups that mentioned `lens-hook.sh` (taking user hooks in the same group with
it), could leave empty events behind, and wrote the file unconditionally.
A wrong write here breaks Claude Code startup, so the installer must never
write something it cannot round-trip.

## Decision

- **Identify our entries by command substring.** A hook entry is ours when its
  `command` contains `lens-hook.sh`; the status line is ours when its
  `command` contains `statusline-command.sh`.
- **Remove per entry, not per group.** Only our entries leave a matcher group.
  A group or event that becomes empty because of that is dropped; user groups
  that were already empty are left alone. Our entries from `hooks.json` are
  then appended, so a re-run produces the same file.
- **Status line.** Set when absent or ours (keeping our `refreshInterval` and
  `padding`; `--refresh-interval` overrides). Someone else's status line is
  left alone with a warning. With `--force` it is replaced and the old block is
  saved to `claude-lens/previous-statusline.json`; `--uninstall` restores it.
- **Validate first.** `settings.json` must be a JSON object; otherwise abort
  before any file is touched. A missing file is treated as `{}`.
- **Write only on change.** "Changed" means `jq -S` of before and after
  differ, so a file that already matches is not reformatted or backed up. When
  it changes, the old file is copied to `settings.json.bak-claude-lens-<time>`
  and the new content is written to a temp file in the same directory, then
  moved into place (atomic; a symlinked `settings.json` is written through).
- **Paths.** Commands keep the portable `~/.claude/` spelling for the default
  directory. With `--claude-dir` the path is absolute and double-quoted so
  spaces survive; directories containing `"`, `$`, a backtick or a backslash
  are refused.
- **Scripts.** A differing installed `statusline-command.sh` or `lens-hook.sh`
  is saved as `*.bak-<time>` before being overwritten, with a warning that local
  edits belong in config `render_*` functions.
- **No environment changes.** The CLI lives in `~/.claude/claude-lens/`;
  `PATH` and rc files are never edited. `--bin-dir` adds a symlink on request.
- **Dry run** prints the plan and `diff -u` of the sorted before/after JSON and
  writes nothing.

## Consequences

- User hooks sharing a group with ours survive, and install, re-install and
  uninstall are idempotent (a test asserts byte-identical output).
- A user entry whose command text happens to contain `lens-hook.sh` would be
  treated as ours; this is accepted for the simple, auditable rule.
- Reordering: our entries always move to the end of an event on re-run, which
  only matters if the user inserts entries after ours.
- The jq filters are the part of the contract that must be kept in step with
  `hooks.json` (events we no longer ship are removed on upgrade).
