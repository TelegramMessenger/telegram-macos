---
description: Port a feature, screen, animation or logic from telegram-ios
argument-hint: <feature words, iOS string key or iOS type>
---
# Port from telegram-ios

## Request
$ARGUMENTS

---

1. Make sure `submodules/telegram-ios` has sources (`git submodule update --init --reference <main checkout>/.git/modules/submodules/telegram-ios -- submodules/telegram-ios`); never commit its pointer.
2. Run `tools/tgdocs/tgdocs ios "<the request>"`. Read every iOS file it ranks first, the iOS `CLAUDE.md` guide it names, and the macOS screens and modules it lists. If the feature exists here, extend it.
3. Read `docs/PORTING_FROM_IOS.md` (`tgdocs show PORTING_FROM_IOS`): the concept map, strings, the animation translation table, the logic checklist and "Don't port bugs".
4. Before coding, write down in your reply: the state machine, the edge cases from the API (not from the iOS UI), the server flags with their defaults, whether the iOS path is the product default (killswitches, Debug Settings, v2 screens), and anything in the iOS code that looks wrong, checked against the API, Desktop or Android behaviour and `git -C submodules/telegram-ios log -- <file>`.
5. Port: a Loom document and library (`tgdocs how "add a screen"`), our string keys (plurals `_one`/`_other`), exact curves from the translation table, macOS input (hover, right click, keyboard, resizable windows), 10.13 availability. TelegramCore is shared: call it.
6. Tests from the spec, then `tools/tgcheck --changed` and `tools/tgprecommit`. Report what you ported, what you deliberately did differently from iOS and why, and how to see it in the app.
