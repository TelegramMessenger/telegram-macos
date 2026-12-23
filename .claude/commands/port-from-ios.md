---
description: Port a feature, screen, animation or logic from telegram-ios
argument-hint: "<feature, iOS key or type>"
---
# Port from telegram-ios

$ARGUMENTS

1. Read [AGENTS.md](../../AGENTS.md) and run `tools/tgdocs/tgdocs how "port a feature from telegram-ios"`. If sources are missing, run `git submodule update --init -- submodules/telegram-ios`. Leave its pin unchanged.
2. Run `tools/tgdocs/tgdocs ios "Frozen Account"` with the requested feature. Check the ranked sources, nearby guides and existing macOS implementation against [PORTING_FROM_IOS.md](../../docs/PORTING_FROM_IOS.md).
3. Describe the state transitions, API edge cases, server defaults and active iOS path. Reuse shared TelegramEngine behavior. Adapt input, motion and availability for macOS 10.13.
4. For UI follow [START_HERE §4 and §5](../../docs/START_HERE.md#4-fixing-a-ui-bug) for live edits, skin contracts and navigation by ID. Verify both themes and test changed behavior per [§7](../../docs/START_HERE.md#7-testing). Run `tools/tgprecommit` and explain intentional differences.
