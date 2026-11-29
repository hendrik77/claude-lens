# 7. Git status cache

- Status: accepted
- Date: 2026-11-29

## Context

The v1.0 `git` module ran two git processes per render (`rev-parse`, then
`status --porcelain`). The status line renders on every assistant message and
on a timer, so in a large repository `status` dominated the render time. The
module also could not show ahead/behind, and a repository's `core.fsmonitor`
program would have run on every refresh.

## Decision

- One call: `GIT_OPTIONAL_LOCKS=0 git -c core.fsmonitor= -C "$CWD" status
  --porcelain=v2 --branch [-uno]`. It yields the branch (`branch.head`), the
  commit (`branch.oid`, shortened to 7 characters for a detached HEAD),
  `branch.ab` and, by the presence of any entry line, dirty. Needs git 2.11;
  the lock variable needs 2.15 and is ignored by older versions.
- `core.fsmonitor=` (empty) switches the hook off on every git version. In
  git 2.16 to 2.35 the key is a hook path and an empty path is normalised to
  "unset"; from 2.36 it is a boolean and the empty string parses as false.
  `core.fsmonitor=false` would run a program named `false` on the old versions.
  Verified on git 2.43 with a canary hook; the old-version behaviour follows
  git's config code and is not tested here.
- `GIT_UNTRACKED` and `GIT_AHEAD_BEHIND` accept `0|false|no|off` as off and
  anything else as on.
- The result is cached in `$CLAUDE_LENS_CACHE/git-<key>` (default
  `~/.claude/lens/cache`). Line 1: `v1 <epoch> <gitdir>`. Line 2, tab separated:
  `GIT_UNTRACKED`, `repo|norepo`, head, ahead, behind, dirty, cwd.
- A hit needs: format `v1`, same cwd and `GIT_UNTRACKED`, age < `GIT_CACHE_TTL`
  (from `CLAUDE_LENS_NOW`/jq's clock), and none of `<gitdir>/index`, `HEAD`,
  `logs/HEAD`, `FETCH_HEAD` newer than the cache file (`-nt`, a bash builtin).
  `logs/HEAD` is an addition to the minimum set: a commit on a branch moves the
  branch ref, not `HEAD`, and `--allow-empty` commits leave the index alone.
- The hit path forks nothing: the key is a pure-bash hash, the file is read with
  `read`. Only a refresh pays for `status` and `rev-parse --git-dir` (not
  `--absolute-git-dir`, which needs git 2.13; the relative result is made
  absolute in bash). The key is two 32-bit rolling hashes, not `cksum`, to avoid
  a fork per render; the cwd stored in the entry catches collisions.
- "Not a repo" is cached (`norepo`, gitdir `-`, TTL only).
- Writes go to `<file>.<pid>` and are moved into place. If the directory cannot
  be created or written the module works uncached. `GIT_CACHE_TTL=0` neither
  reads nor writes the cache.
- The cache lives in a subdirectory, and the hook's cleanup only matches
  `*.json` at depth 1 of `~/.claude/lens`, so it is never deleted by it.
- Output: `main* ↑2↓1` (full), `main*↑2↓1` (compact). `GIT_AHEAD_BEHIND=0`
  restores the v1.0 text. A detached HEAD shows the short sha instead of `HEAD`.

## Consequences

Changes that only the TTL catches (none of index, HEAD, logs/HEAD,
FETCH_HEAD moves): edits to tracked files that are not staged, new untracked
files, `git push` (ahead count), `git branch -u` / upstream changes, changes to
the remote-tracking refs made without a fetch,.
Everything that rewrites the index, moves HEAD or the branch ref (commit,
checkout, add, reset, rebase, merge) or fetches invalidates at once.

- Cache hit: no git or other forks. Measured with `GIT_CACHE_TTL=5`, a one-module
  render takes about 10 ms against 14 ms uncached on a tiny repo; the gap grows
  with repository size.
- Where the file system's mtime has one-second
  resolution (bash 3.2 `-nt`), a change in the same second as the cache write
  is also seen only after the TTL.
- In a linked worktree `FETCH_HEAD` belongs to the main repository and is not
  watched; fetched commits show up after the TTL.
- Ahead/behind appears by default. This is rendered text gaining information,
  allowed by ADR-0005 because `GIT_AHEAD_BEHIND=0` switches it off. The
  detached-HEAD label and the now-visible branch of a repository without commits
  are listed under Changed.
- A background refresh was considered and rejected: a detached process holding
  the status line's stdout would complicate output handling.
