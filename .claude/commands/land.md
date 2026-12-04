---
description: Prepare a change for landing (checks, commit, squash); never pushes on its own
argument-hint: [base revision, default origin/beta]
---
# Land a change

Base: $ARGUMENTS (default `origin/beta`)

1. Read `tools/tgdocs/tgdocs how "land a change"` and `docs/START_HERE.md` §11.
2. `tools/tgprecommit --base <base>` must pass, and the tests it lists must pass (`--run-tests` for the swift and testcache ones). A markup-only change (`.loom`, mocks, strings, docs) lists no tests: look at it in the running Debug app and land it.
3. Commit with explicit paths as `TZ=Asia/Dubai git -c user.name=tmacos -c user.email= commit -- <paths>`; no co-author or "Generated with" lines. Squash a branch into one commit when the owner asks for it.
4. Check that no submodule pointer moved by accident and nothing became a symlink: `git -c diff.ignoreSubmodules=none diff --raw <base> HEAD | awk '$2=="120000" || $1==":160000" || $2=="160000"'` lists only an intended `packages/Loom` or `tools/agent-harness` move.
5. Do not push unless the user explicitly asked for this change to be pushed. Report the commit hashes and the worktree path.
