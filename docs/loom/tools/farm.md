# fw: where farm agents work

`tools/farm/fw` is the one program every agent on the farm machines works through. It gives an agent a warm checkout with its build folders, runs the usual tools with the right flags, and cleans up when the agent ends. Python 3.9, standard library only; the numbers of each machine are in [hosts.json](../../../tools/farm/hosts.json).

## Slots

A slot is a permanent folder `~/farm/slots/<n>/`. Its path never changes, so builds stay warm from agent to agent.

| Folder | What | At the end |
|---|---|---|
| `tree` | Checkout of Telegram with every submodule | Commits and edits are saved, then it is clean again |
| `dd` | The only DerivedData | Stays |
| `spm` | Package and cargo builds, one folder per package. Each package's `.build` links here, so a bare `swift build` is warm too | Stays |
| `out` | App copy with its profile, logs, frames (`$LANE_DIR`) | Deleted |
| `tmp` | `$TMPDIR` | Deleted |

`tree` has a git folder of its own that borrows the objects of `~/projects/telegrammacos`. The submodules and the built libraries of `core-xprojects` are APFS clones of the pinned sets that `~/projects/pins/refresh-pins.sh` builds once per machine. When a set changes, only files with different contents are replaced. `packages/Loom` and `tools/agent-harness` are real submodules, so you can commit and push there.

## Commands

```
fw start <lane> [--base beta|<commit>]   take a slot at the newest beta and print its folders
fw sync                                  rebase your commits on the newest beta and update the pins
fw build app | package <P> | loom | rust <folder>
fw test <package> [<target> | <Class>[/<test>]]
fw app run | stop | shot [<file>] | dev <tgdev command>
fw vm linux|windows [--build] <command>  your own folder in a virtual machine (Studio only)
fw vm put linux|windows <file>...
fw commit <message> <path>...            tmacos, Dubai time, [skip ci]
fw push                                  rebase on beta and push, again when beta moved
fw run <lane> <prompt file> [--codex] [--resume <session>] [--base <commit>]
fw shell <command>                       one command inside the slot's sandbox
fw pins send <host>                      copy the pinned set of beta to a Mac that can't build it
fw status [--quick]                      slots, lanes, sizes, disk, builds, load
fw end [<lane>] | fw reap                give the slot back; clean up after dead agents
```

Heavy builds take turns (`builds` in `hosts.json`). The kernel frees a place when its build ends or dies. Builds run at a lower priority, and one waits up to 5 minutes while the load is over twice the number of cores. A build prints only its errors; the full log is in `out/logs`.

## Agents

`fw run` starts `claude -p` (with `--codex`, `codex exec`) in a slot and writes `~/farm/claude/<lane>.jsonl`, `.log`, `.out.md` and `.exit`. The agent runs in a macOS sandbox. It can read everything and write only to:
- its slot;
- `~/farm/handover/<lane>/` and `~/farm/<lane>.report.md`;
- the shared caches of Xcode, SwiftPM and cargo, and Claude's and Codex's own state;
- this slot's own test profile of the app (`fw<n>`), which is deleted at the end too.

A write anywhere else fails with `Operation not permitted`. macOS has no sandbox inside a sandbox, so SwiftPM's and Xcode's own ones are off in a slot (`--disable-sandbox`, `IDEPackageSupportDisablePluginExecutionSandbox`, `SWIFTC_DISABLE_SANDBOX`). The app's helpers are started by launchd and keep theirs. `/bin/ps` runs outside because it is setuid. The per-user temporary folder of macOS stays writable, since xcodebuild needs it; the `mktemp` wrapper keeps your own temporary files in the slot.

## The end

`fw end` runs when the agent finishes. After a crash, a kill or a reboot the next `fw` command does it, or launchd within 10 minutes. It stops what still runs in the slot and saves commits (`.bundle`), edits (`.patch`) and new files to `~/farm/handover/<lane>/<time>/`. Then it empties `out` and `tmp`, deletes the lane's folders in the virtual machines and cleans the tree. For a pinned clone, `<repository>.deleted.json` lists deleted file and link paths relative to that clone; apply those deletions before the saved file copies. Files over 50 MB are named in `<repository>.not-saved.txt` instead of saved. Over the slot's limit the oldest package builds go first, then the app build. DerivedData that a bare `xcodebuild` made in the home folder for this tree is deleted too.

The shared caches have a limit as well (`shared_gb`): while nothing builds, `fw reap` deletes the entries not used for longest.

When the disk has less than `free_gb` left, `fw start` first empties the builds of free slots, the oldest first, and refuses if that isn't enough.

## Installing

`tools/farm/fw install` copies the program to `~/farm/bin/fw` and lets launchd run `fw reap` every 10 minutes. Tests: `python3 -B tools/farm/tests/test_farm.py`.
