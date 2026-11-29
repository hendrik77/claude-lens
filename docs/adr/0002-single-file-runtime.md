# 2. Single-file runtime with append-only regions

- Status: accepted
- Date: 2026-11-29

## Context

The status line is installed by copying `statusline-command.sh` (and
`lens-hook.sh`) into `~/.claude/`. Claude Code runs the script on every redraw,
so it must start fast and must work wherever the file lands, including manual
installs by users who only fetch one file.

Several features (presets, per-project config, a git cache, cost and rate-limit
modules, stats) are built in parallel and all touch the same script. A `src/`
tree with a build step that concatenates it was considered. It would keep merge
conflicts small, but a stale generated file is easy to ship, manual installs
get harder, and the generated file would still be what users read and debug.

## Decision

- The runtime stays one file, `statusline-command.sh`, plus the separate hook
  script. No build step, no sourced helper files.
- The file is a library: nothing runs on `source`. `main` runs only when the
  file is executed (`[[ "${BASH_SOURCE[0]:-$0}" == "$0" ]]`), so tests and the
  preview tool can source it and call functions.
- To keep parallel work mergeable, the file has marked, append-only regions
  (`# >>> lens:<name>` ... `# <<< lens:<name>`): `color-roles`, `conf-schema`,
  `modules`, `payload-fields`, `defaults`, `preset` and `project-config`.
  A task edits only its own region and appends to the shared lists (one line
  per entry, so two tasks never touch the same line).
- The pipeline is fixed: `lens_init_env`, `lens_load_global`,
  `lens_read_payload`, `lens_load_project`, `lens_apply_preset`,
  `lens_apply_defaults`, `lens_theme`, `lens_colours`, `lens_render`.
- Built-in modules are `_mod_<name>_<full|compact>` functions that return their
  text in `REPLY` (no subshell). A `render_<name>_<mode>` function defined in
  the user's config replaces the built-in and prints to stdout. Custom modules
  therefore live in `statusline.conf` and survive upgrades of the script.

## Consequences

- One file to install, read and attach to a bug report.
- The file grows. Regions and the pipeline names are the structure; reviewers
  should reject edits outside a task's own region.
- When the script is executed it sources the config at top level, so
  `declare` and `typeset` in the config create globals as in v1.0. Library
  users load it through `lens_load_global`, where only plain assignments are
  global (bash 3.2 has no `declare -g`).
- Names starting with `_` or `lens_` are reserved for the script; a config
  that redefines `main`, `paint` and the like cannot break rendering.
- A later split into several files stays possible, but would be a new decision.
