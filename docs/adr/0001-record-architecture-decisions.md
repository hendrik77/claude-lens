# 1. Record architecture decisions

- Status: accepted
- Date: 2026-11-29

## Context

claude-lens is small, but its constraints (one runtime file, bash 3.2, no
dependencies beyond jq) shape every change. Parallel contributors and agents
need to know why things are the way they are without reading the whole history.

## Decision

We record significant decisions as short ADRs in `docs/adr/NNNN-title.md`,
numbered in order, in a MADR-lite format: Status, Context, Decision,
Consequences. An ADR is immutable once accepted; a later ADR supersedes it
and says so in its Status line.

## Consequences

- New contributors can find the reasoning behind platform, config and test
  decisions in one place.
- Decisions that change the compatibility contract need an ADR before code.
- Small overhead per decision: a page, written in the same PR as the change.
