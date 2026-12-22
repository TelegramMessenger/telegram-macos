---
description: Prepare and commit a change, leaving push for explicit approval
argument-hint: "[base revision, default origin/beta]"
---
# Land a change

$ARGUMENTS

1. Read [AGENTS.md](../../AGENTS.md) and run `tools/tgdocs/tgdocs how "land a change"`. Use the supplied base or `origin/beta`. Check the branch and separate your work from other changes.
2. Run `tools/tgprecommit --base <base>` and the applicable checks in [START_HERE §7](../../docs/START_HERE.md#7-testing). For markup alone, verify day and night in the isolated Debug app.
3. Stage explicit paths. Commit only those paths with `TZ=Asia/Dubai git -c user.name=tmacos -c user.email= commit --only -m "<message>" -- <paths>`. Omit trailers. Check the committed diff and gitlinks per [§11](../../docs/START_HERE.md#11-landing).
4. Report the branch, commit IDs and results. Push only on explicit request. For a beta release follow [SHIPPING_BETA.md](../../docs/SHIPPING_BETA.md), including confirmation of the release notes.
