# 10. Two-line split counts rendered modules

- Status: accepted
- Date: 2026-11-29

## Context

`SECOND_LINE_BREAK=N` is documented as "wrap after module N onto line 2". In
v1.0 it cut the `MODULES` word list by position. A module that was hidden (no
git repo, no hook state) or unknown still took a slot, so line 1 could hold
fewer than N modules or be empty. Two goldens (`two-line-hidden-module-shifts`,
`two-line-narrow`) recorded that.

## Decision

Line 1 holds the first N modules that actually rendered in compact mode, line 2
the rest. A non-numeric value counts as 0 (off). The two goldens were updated.

## Consequences

- Output matches what the setting says; hidden modules no longer shift the wrap.
- Users who compensated for hidden modules by raising N may see a different
  split. This is listed under Changed in the 1.1.0 changelog and is within
  ADR-0005 (layout of rendered text, not a config key's meaning).
