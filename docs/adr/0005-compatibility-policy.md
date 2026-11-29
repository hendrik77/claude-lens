# 5. Compatibility and semver policy

- Status: accepted
- Date: 2026-11-29

## Context

Users edit `statusline.conf`, wire `statusline-command.sh` and `lens-hook.sh`
into `settings.json`, and may script against the hook state files. Releases
follow semver. We need a definition of "breaking" that lets the rendered text
improve without forcing a major version.

## Decision

The contract (a change that breaks it needs v2.0, announced as a deprecation in
a minor release first):

- config keys and their meaning, including the rules for empty values and
  `COLOR_<ROLE>` ("declared, even empty, beats the theme");
- the config file being bash that is sourced before the payload is read;
- install paths and the `settings.json` command;
- the hook state file schema (`~/.claude/lens/<session>.json`) and the stats
  schema;
- the CLI flags of `claude-lens` and `install.sh`;
- the module contract: `render_<name>_full` and `render_<name>_compact` print
  to stdout, and a module is hidden by printing nothing.

Not part of the contract:

- rendered text gaining information (for example git ahead/behind), as long as
  a key can switch it off;
- preset contents;
- internal functions whose names start with `_`.

Within a minor release the following are allowed and listed under Changed or
Fixed in the changelog:

- v1.1: a `render_*` function defined in `statusline.conf` now overrides the
  built-in module of that name (in v1.0 the built-in won, because the config
  was sourced before the functions were defined). Two-line mode
  (`SECOND_LINE_BREAK`) counts the modules that rendered, not positions in
  `MODULES`. Line width is counted in characters in the C locale. Rounding is
  half up on integers. A non-numeric `SECOND_LINE_BREAK`, `MAX_WIDTH`,
  `BAR_WARN` or similar value falls back to its default.

## Consequences

- Release notes must say when a change touches the contract's edges.
- Users who relied on a hidden module taking up a slot in `SECOND_LINE_BREAK`
  have to adjust the number.
