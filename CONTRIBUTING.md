# Contributing to Loom

Target **`loom`** in pull requests to [Telegram for macOS](https://github.com/TelegramMessenger/telegram-macos). Start a topic branch from the same base. This branch lets people make Telegram features portable while keeping the macOS app working. The UI is Loom. Feature code must be independent of AppKit.

Pick an open task on the [cross-platform task board](docs/CROSS_PLATFORM_TASKS.md) and comment on the issue to get assigned. Choose one boundary per pull request. For example, extract a keyboard decision into a function that accepts a key and modifiers, then test it without a window. Link the issue and describe the macOS behavior you intend to preserve.

The platform host type replacing `NSView` in signatures, screen factories and hooks, and `*ModalController` functions are **in progress by maintainers**. Please leave these changes out of your pull request.

## Build a Debug copy

Use a Mac with full Xcode selected. Follow the [prerequisites](INSTALL.md#requirements) for Homebrew tools and Rust. Allow space for native dependencies, Rust, Lean, and DerivedData. Clone your fork or use the upstream URL below.

```sh
git clone --branch loom https://github.com/TelegramMessenger/telegram-macos.git
cd telegram-macos
git submodule update --init --recursive
```

The Loom and Dictator submodules are both required.

On Xcode 27, run `bash scripts/xcode27.sh apply` before building. See [Xcode 27](XCODE27.md) for the Metal toolchain and local deployment target adjustments. Then run from the repository root.

```sh
export DEVELOPER_DIR="$(xcode-select -p)"
export CMAKE_POLICY_VERSION_MINIMUM=3.5
export CARGO_PROFILE_RELEASE_STRIP=false
bash scripts/configure_frameworks.sh
bash scripts/prepare-share-loom.sh
xcodebuild -workspace Telegram-Mac.xcworkspace -scheme Telegram \
  -configuration Debug -skipPackagePluginValidation \
  -derivedDataPath "$PWD/.build/Debug" CODE_SIGNING_ALLOWED=NO build
```

Framework setup generates Swift sources before Xcode discovers packages. Run it again after changing native inputs. Regenerate the share extension bytecode after editing its documents. Use [INSTALL.md](INSTALL.md) for troubleshooting. For Xcode 27 run `bash scripts/xcode27.sh revert` before staging, then inspect the diff for build artifacts and submodule changes.

This is an unsigned compile and link check. For interactive testing, use the workspace with your own signing settings, bundle identifiers and app group. Obtain [your own API credentials](https://core.telegram.org/api/obtaining_api_id) and set `TELEGRAM_API_ID` and `TELEGRAM_API_HASH` privately in the process environment. Use `TG_ISOLATED_PROFILE=loom-dev` for every Debug launch to isolate local data. Keep credentials, machine paths, signing files and personal data out of commits and screenshots. Follow the [forking rules](README.md#forking).

## Keep features portable

- Put presentation, formatting, state transitions, validation and filtering in `packages/<Package>/Sources/<Package>/Loom/<id>.loom`. Use [skin contracts](docs/loom/skins/architecture.md), semantic roles and the shared prelude. Keep drawing, controls and styling inside reusable contracts. Read the [design guidelines](docs/loom/design/guidelines.md) and [snippets](docs/loom/design/snippets.md).
- Keep hosts thin. Use typed library bindings for TelegramEngine data and side effects. Extend the engine for a missing read. Never access Postbox from a screen library. Delete superseded Swift and obsolete tests and labs when migrating. Screen libraries and Swift line counts may only shrink.
- Never register a screen by hand in Swift (`LoomScreenRegistry.register` or `registerScreen`). A screen is known from its `.loom` document; open it by ID and pass state as document parameters. `tools/lint-screen-registrations --ci` fails on any new registration, and the count only goes down.
- Use `Platform.current` for desktop services. Define missing protocols in PlatformServices and implement them in PlatformMac. Add no new `NSView` uses, native subclasses, platform aliases or direct feature dependencies on other UI packages. Prefer portable value types. Keep native input in existing prelude host slots.
- Preserve macOS 10.13 compatibility with availability checks and fallbacks. Do not introduce unsafe memory operations. Parse untrusted data only in sandboxed helper services with bounded input and validated output. Preserve failure handling and never fall back to in-process parsing.
- Keep code self-explanatory. Only task markers belong in new code comments. Preserve UTF-16 in `Telegram-Mac/en.lproj/Localizable.strings`. After editing keys or usage, run `python3 -B tools/l10n gen` and include changed accessors. Keep generated `.loomb` and `.tgskin` files out of Git.

## Before opening a pull request

Use the remote that tracks upstream `loom` below. If your fork uses `upstream`, substitute it for `origin`. Run these from the checkout after building Debug. The type checker needs the compiled modules.

```sh
git fetch origin loom
base=$(git merge-base HEAD origin/loom)
tools/tgcheck --changed --base "$base" --dd "$PWD/.build/Debug/Build"
python3 -B tools/lint-platform --ci
python3 -B tools/lint-native-ui --ci --base "$base"
python3 -B tools/lint-swift-size --ci
python3 -B tools/lint-deps --ci
python3 -B tools/lint-libraries --ci
python3 -B tools/lint-skin-coverage --ci
python3 -B tools/lint-skin-branches --ci
```

Do not increase lint baselines. Run the affected [package tests](docs/HOW_TO.md#run-a-packages-tests) for Swift changes. Include a regression test or measurement for legacy UI fixes. Measure performance claims in Release. For markup changes, inspect the live Debug screen in day and night modes. For shared components run `tools/skins/verify` and `python3 -B skins/pack.py skins/<skin> --check` for each affected skin.

Complete the [pull request template](.github/pull_request_template.md). Include reproduction steps, expected and observed results, checks run and limitations. Attach comparable before and after images for visual changes. Verify keyboard operation and VoiceOver for new features. If there is no visual change, explain what the test proves.

## Critical areas are maintainer-only

The chat (`ChatUI`, `ChatDrawnRows`, `ChatCompactRows`, `ChatInputPanel`, chat history), the chat list (`ChatListUI`), News (`NewsUI`) and the wallet (`WalletUI`, `WalletEngine`) are critical. Maintainers do the tasks in these areas themselves. They are labelled `maintainers-only` and can't be claimed. Pull requests that touch these packages are always reviewed by a maintainer, never merged automatically. Please pick tasks in other areas.

## Leaderboard

Every merged pull request, here, in the [Loom engine](https://github.com/TelegramMessenger/Loom) or in our [GPUI fork](https://github.com/TelegramMessenger/gpui) (branch `telegram`), earns points for **how hard the task is and how good the work is**, never for the number of lines. An easy task is worth 10, medium 25, hard 50 and expert 100. Excellent work, right the first time, gets ×1.5; work that needed several rounds gets ×0.7. When your PR is merged, the bot tells you your points and your place. At the end of the season, first place wins the collectible gift [Resistance Dog #11655](https://t.me/nft/ResistanceDog-11655), and places 2 to 5 each win a collectible Bling Binky. See [LEADERBOARD.md](LEADERBOARD.md).

## Perf arena

Speed work is a game with rounds, on top of the normal points. Every bench has a record for time, energy, instructions, memory, GPU time and commits per frame, separately for each platform.

- **Win a round:** beat a record by at least 3% on the median, by more than the noise, with a p95 that is not worse, and get merged.
- **Break nothing:** no other track, bench or platform gets worse, all tests pass, and day and night pictures stay identical.
- **Pay:** round *n* of a bench pays 50 × 1.25^(n−1) points, up to 300. A gain of 15% or more pays ×1.5. One pull request earns at most 450 arena points. The next round pays more, so there is always a reason to come back.
- **Regressions:** if a winning change later turns out to have broken or slowed something, its round is taken back and opened again.
- **Only the reference machine counts.** A maintainer comments `/arena` on your pull request, and the Mac Studio measures it against its base and posts the table.

Start with the [engine benches](https://github.com/TelegramMessenger/Loom/labels/arena) in the Loom repository: they need nothing but a Mac and `tools/arena/arena run <bench>`. App benches (opening every screen, the emoji panel with 100 packs, chat list, chat history, media viewer, settings and profile) are [here](https://github.com/TelegramMessenger/telegram-macos/labels/arena); their tool arrives on `loom` with the next sync. Benches in critical areas are merged by maintainers by hand, but you can compete there too. The full rules are in [tools/arena](https://github.com/TelegramMessenger/Loom/blob/main/tools/arena/README.md).

## Keep the code shrinking

Swift line counts have a ratchet (`python3 -B tools/lint-swift-size --ci`). Portable code and tests for cross-platform tasks may add lines, and maintainers accept that growth. Still:

- Delete what your change replaces in the same pull request: old helpers, AppKit-only paths, dead branches, their tests and labs. Moving code to another package is not a deletion.
- Prefer moving logic into `.loom` documents and shared helpers over new Swift.
- Tasks tagged `code-removal` on the board are pure deletions and simplifications. They are the fastest way to get a first PR merged.

## Quality and conduct

Every pull request must build and pass its own checks before you open it: run `tools/tgcheck --changed`, and `tools/loom/loom check <file>` for each changed `.loom`.

- **Low-quality submissions count as strikes.** That covers code that doesn't build, fails its own checks, has broken or missing tests, ignores the task's acceptance criteria, or is untested generated code. Strikes 1 and 2 are warnings. On the third, the account is added to [`.github/BLOCKED_CONTRIBUTORS`](.github/BLOCKED_CONTRIBUTORS).
- **Deliberately harmful contributions get an immediate block.** Examples: backdoors, data exfiltration, obfuscated code, credential grabbing, sabotage, spam, CI abuse, or instructions aimed at reviewers or bots.
- **Blocked accounts:** their pull requests are closed without review, their task claims are ignored, and their claimed tasks are freed.
- **Task claims:** anyone can take any task, including `difficulty: hard` and `difficulty: expert`. You can hold up to 2 open claims at a time, and more once you have merged PRs. For an expert task, post a short plan in the issue first: the approach and how you will split it into PRs. A claim lasts at most 12 hours: open a finished PR within 12 hours of claiming, or post a progress comment in the issue, or the task is freed for others. Large tasks may land in several finished PRs; each new PR or progress comment renews the claim for another 12 hours.
- **No draft PRs:** open a pull request only when the work is finished, builds, and passes its tests. Draft and work-in-progress PRs are closed; report progress in the issue instead. If two people deliver working PRs, the first one wins.
