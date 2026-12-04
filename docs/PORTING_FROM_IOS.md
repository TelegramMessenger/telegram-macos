# Porting from telegram-ios

How to port a feature, a screen, an animation or a piece of logic from telegram-ios to Telegram for macOS: where the iOS code is, what each iOS concept becomes here, how to translate animation constants exactly, what to check in the logic, and how to avoid porting iOS bugs. `tools/tgdocs/tgdocs ios "<feature, string key or iOS type>"` does the lookups below in one command; `tgdocs how "port a feature from iOS"` prints the short recipe.

## The iOS checkout

- `submodules/telegram-ios` is pinned by this repository (`git ls-tree HEAD submodules/telegram-ios`). It is read-only for us: never edit it, never commit a moved pointer or a symlink in its place. In a worktree, check it out with `git submodule update --init --reference <main checkout>/.git/modules/submodules/telegram-ios -- submodules/telegram-ios` (about 15 s), or link a pinned copy with `agent-scratch/link-pins.sh <worktree>`. `tgdocs ios` also finds the main checkout's copy or a `TGDOCS_IOS=<path>` checkout, and says when its commit differs from the pin.
- It is a fork with features the App Store app may not have yet (CoreList, chat list v2, profile and settings v2, News, message widgets, a bubble-free mode). Some are on by default, some only behind Debug Settings or a server killswitch. Before porting a path, find out whether it is the product default (see [Don't port bugs](#dont-port-bugs)).
- Its own guides are the best map of a subsystem: `submodules/telegram-ios/CLAUDE.md` (subsystem index, neighbour descriptors, view frame ownership, the Postbox to TelegramEngine rules), `AGENTS.md` (judging animations from recorded frames) and 55 nested `CLAUDE.md`/`AGENTS.md` files, for example `submodules/TelegramUI/Sources/CLAUDE.md` (chat history, send animation), `submodules/TelegramUI/Components/CoreList/CLAUDE.md` and `docs/chat-list/chat-list-controller.md` (a behavioural spec of the chat list with a bug catalogue). `tgdocs ios` prints the nearest guide for every file it finds; read it first.
- **TelegramCore, Postbox, SwiftSignalKit, MtProtoKit and TelegramApi are shared** with this app (`submodules/telegram-ios/submodules/TelegramCore`). Logic there is not ported: call it. A bug there is fixed in telegram-ios, not worked around here. TelegramCore's public API changes in place without compatibility shims, so after a pin move our call sites follow it.

## Map of iOS concepts

| iOS | macOS |
|---|---|
| A screen: `ViewController` + `ASDisplayNode` "ControllerNode" pair, `ItemListController`, or a ComponentFlow `ViewControllerComponentContainer` | A Loom document `packages/<Pkg>/Sources/<Pkg>/Loom/<id>.loom` with a per-screen `<Feature>LoomLibrary.swift`; the host only registers the id ([HOW_TO](HOW_TO.md#add-a-screen-modal-or-panel)) |
| ComponentFlow `Component` + `View.update(component:availableSize:state:environment:transition:)` | A Loom `component` or a prelude component (`Card`, `Row`, `SwitchRow`, `Header`, `Footer`); `update(...)` logic becomes `state`, sources and actions of a library |
| `ComponentState.updated(transition:)` | Assigning `state` in an action; animated with `withAnimation` |
| `ItemListNodeEntry` enum + `ItemListControllerState` | `Card`/`Row` sections in a settings document; entries become `for … key …` over data from the library |
| `SheetComponent`, `ResizableSheetComponent`, `.modalSheet` | `meta presentation = "modal"` (a `LoomModalController`) |
| `ListView`/CoreList rows, `ListViewItemNode` | A keyed row in a Loom `List` (`for item in items key item.id`); big lists have custom hosts (`ChatListLoomBody`, `ChatLoomHistoryListHost`) |
| `ChatMessageItem` → `ChatMessageBubbleItemNode` → `ChatMessage*BubbleContentNode` | `prepareEntries` → `ChatCompact*Item` / `ChatHistoryMessageRow` → a drawn `chat.history.drawn.*.loom` component or a hosted row ([Chat history and bubbles](#chat-history-and-bubbles)) |
| `ContainedViewLayoutTransition`, ComponentFlow `ComponentTransition` | `.animation(…)`, `withAnimation(…)`, `.transition(…)` in Loom; `ContainedViewLayoutTransition` in `packages/LoomNative/Sources/LoomNative/Motion` for native hosted views ([Animation](#animation)) |
| `context.engine.<area>.…` (`TelegramEngine`) | The same `TelegramEngine` through `context.engine`; in a document `import telegram` reads ([engine/telegram-api.md](loom/engine/telegram-api.md)) or a library function |
| `AccountContext` (`submodules/telegram-ios/submodules/AccountContext/Sources/AccountContext.swift`) | `AccountContextProtocol` (`packages/TelegramContext/Sources/TelegramContext/AccountContextProtocol.swift`); packages take `any AccountContextProtocol` and reach app-only code through hooks |
| `SharedAccountContext.make…Controller(...)` factories | `LoomScreens.open(id)`, `navigate.*` in a document, `FeatureNavigationHooks` or an `AppAction`; never an import of another screen package |
| `presentationData.theme` | `theme` (`TelegramTheme`) in Swift; colour and font tokens in documents ([design/README.md](loom/design/README.md)) |
| `presentationData.strings.Foo_Bar` | `l10n("Foo.Bar")` in a document, `L.foo.bar` in Swift ([Strings](#strings)) |
| `context.currentAppConfiguration.with { $0 }` | `context.appConfiguration` ([Server flags and limits](#server-flags-and-limits)) |
| `context.userLimits` / `UserLimitsConfiguration` | `context.premiumLimits` (`PremiumLimitConfig`) and the same TelegramCore readers |
| `Promise`, `ValuePromise`, `combineLatest`, `deliverOnMainQueue`, `startStrict` | The same SwiftSignalKit in Swift ([swift/StateWithSignals.md](swift/StateWithSignals.md)); a library source publishes the state the document shows |
| `UIPanGestureRecognizer`, long press, swipe actions | Click, right click (`menu` event, `ui.menu`), hover (`onHover`), scroll and trackpad swipes (`onSwipe`), keys (`on key(name, modifiers)`) ([Input and platform differences](#input-and-platform-differences)) |
| Safe area, keyboard insets, size classes | Resizable windows, split view widths, modals of fixed width; no keyboard insets |
| `HapticFeedback`, `UIImpactFeedbackGenerator` | Nothing (drop it) |
| `UIView.animationDurationFactor()` (Slow Animations) | `NSView.animationDurationFactor()` in LoomNative |

## Finding the iOS code and its macOS counterpart

1. **By a visible string.** Find the iOS key in `submodules/telegram-ios/Telegram/Telegram-iOS/en.lproj/Localizable.strings` (UTF-8) and grep its accessor: key `Group.Setup.HistoryTitle` is `strings.Group_Setup_HistoryTitle`. `tgdocs ios Group.Setup.HistoryTitle` (or the accessor, or our key) prints the iOS uses, our key with the same name or the same English text, and where we use it.
2. **By feature words.** `tgdocs ios "star gift upgrade"` ranks the iOS key families that match (`Gift.Upgrade.*`), the files that show the most of them (the feature's UI: `GiftViewScreen.swift`), files by name, the guides, and the macOS files that show the same keys.
3. **By an iOS type.** `tgdocs ios ChatMessageGiftBubbleContentNode` prints the declaration, its module, which macOS pattern it maps to, every `strings.*` it shows with our key (or "none: add a key"), the iOS files that use it and the macOS counterparts.
4. **By hand.** `git -C submodules/telegram-ios grep -n -w <Name>`. Features live in `submodules/TelegramUI/Components/<Feature>` (`Chat/`, `Settings/`, `PeerInfo/`, `Gifts/`, `Stars/`, `Stories/`, `ChatList/` group nested modules; each module is `<Name>/BUILD` + `<Name>/Sources`), the old monolith `submodules/TelegramUI/Sources` (`ChatController.swift` and its `Sources/Chat/ChatController*` extensions), standalone `submodules/*UI` modules (`SettingsUI`, `PremiumUI`, `PeerInfoUI`, `ChatListUI`, …) and logic in `submodules/TelegramCore/Sources/TelegramEngine/<Area>`.
5. **The macOS side.** `tgdocs where "<our text or key>"`, `tgdocs module <Name>` and `tgdocs search "<words>"`. If the feature already exists here, extend it; a port never adds a second implementation beside an existing one.

## Screens

How to recognise the iOS pattern and what it becomes:

- **ItemList** (a free function `fooController(context:) -> ViewController`, an `Entry` enum conforming to `ItemListNodeEntry`, a `State` struct, `combineLatest(presentationData, statePromise.get(), …) |> map { (ItemListControllerState, (ItemListNodeState, Any)) }`). Example: `submodules/telegram-ios/submodules/PeerInfoUI/Sources/GroupPreHistorySetupController.swift`. Port it as a settings document: sections become `Card`s, entries become `Row`/`SwitchRow` with ids, `Arguments` closures become `on tap(id)`/`on toggle(id)` handlers that call the library, the `State` struct becomes the source's record. Copy a macOS settings page (`tgdocs module SettingsUI`) rather than the iOS layout.
- **ComponentFlow** (`final class View: UIView` with `update(component:…)`, `ComponentView<Empty>` children, a `ViewControllerComponentContainer` subclass). Example: `submodules/telegram-ios/submodules/TelegramUI/Components/Settings/ArchiveInfoScreen/Sources/ArchiveInfoScreen.swift`. The layout code (frames computed from `availableSize`) becomes stacks; never port frame arithmetic literally. Child components that match a prelude component use it.
- **Controller + node** (`loadDisplayNode`, `containerLayoutUpdated(_:transition:)`). Example: `submodules/telegram-ios/submodules/TelegramUI/Sources/ComposeController.swift`. The node's state and signals go to the library; the layout goes to the document.
- **Sheets** (`SheetComponent`, `ResizableSheetComponent`): a modal document. iOS sheets grow to the screen height; a macOS modal has a fixed width and the height of its content, with a scroll view when it may not fit ([design/README.md](loom/design/README.md) "Modal anatomy").
- **Lists** (`ListView`, CoreList, `SparseItemGrid`, MediaGrid): a keyed `List` or `LazyGrid`. Neighbour-dependent styling (iOS `neighborDescriptor`, merged corners) becomes data the library computes per row, or the list's own grouping.

What not to bring: iOS navigation bars and their buttons (macOS screens use the window's header and the modal's title row), bottom tab bars, pull to refresh, swipe-back gestures, safe-area handling, `UIScrollView` keyboard avoidance, and iOS-only system pickers.

## Chat history and bubbles

- iOS: `ChatHistoryListNodeImpl` (`submodules/telegram-ios/submodules/TelegramUI/Sources/ChatHistoryListNode.swift`) maps `ChatHistoryEntry` values to `ChatMessageItemImpl`; `nodeConfiguredForParams` chooses the item node (`ChatMessageBubbleItemNode`, sticker and animated sticker nodes); `contentNodeMessagesAndClassesForItem` in `submodules/telegram-ios/submodules/TelegramUI/Components/Chat/ChatMessageBubbleItemNode/Sources/ChatMessageBubbleItemNode.swift` chooses the `ChatMessage*BubbleContentNode` classes for a message. Content nodes measure off the main thread (`asyncLayoutContent()` → width → height → apply).
- macOS: `prepareEntries` in `packages/ChatUI/Sources/ChatUI/ChatHistoryPipeline.swift` turns entries into `ChatCompact*Item`s off the main thread; `drawnCandidate`/`compactCandidate` choose a drawn `chat.history.drawn.*` component or a hosted row ([START_HERE §2](START_HERE.md#2-chat-history-and-message-bubbles), [HOW_TO](HOW_TO.md#add-a-message-kind-to-the-chat-history)).
- Port the **admission rules** of the iOS content-node choice (which media and attributes produce which content) into the factory's checks, and the **measurement** into the compact layout helpers. Port the drawing as a drawn component; never host a new native view for something a drawn row can show.
- Service messages: the text comes from TelegramStringFormatting on iOS (`submodules/telegram-ios/submodules/TelegramStringFormatting/Sources/ServiceMessageStrings.swift`); ours is in `MessageTextUtils` and the service factories. Compare the cases one by one; service texts have many variants (you, channel, group, anonymous admin).
- Prove it with the `chatbubbles` screen-lab corpus and `SCREENLAB_COMPACT_GOLDEN=check`, in both themes and bubble and list modes.

## Strings

- **Keys.** iOS key `A.B.C` has the accessor `strings.A_B_C` (`build-system/GenerateStrings/GenerateStrings.py` replaces `.` with `_`). About 1,200 keys exist in both apps under the same name and about 6,300 of our values appear in the iOS file, often under another key. Reuse our key when one with the same meaning exists (`tgdocs ios <key>` lists them); otherwise add the iOS key name when it fits our naming, so translators can reuse the iOS translation.
- **Plurals.** iOS plural keys end in `_0`, `_1`, `_2`, `_3_10`, `_many`, `_any` (zero, one, two, few, many, other); the accessor takes an `Int32` count. Ours are `_one` and `_other` only (the translation platform supplies the other forms); the `_other` accessor takes an `Int`. Always add both, `_one` above `_other`.
- **Arguments.** iOS formatted keys return a `FormattedString` with the argument ranges (used for bold names); ours return a `String`, and bold or links come from markdown in the value (`**%@**`) or from the host's attributed text. Keep the positional order (`%1$@`, `%2$@`) and the placeholder types; an iOS `%@` count in a plural becomes `%d` here.
- Our file is UTF-16; add keys with the one-line append in [swift/LocalizationArchitecture.md](swift/LocalizationArchitecture.md), then `python3 -B tools/l10n gen`. Never hard-code the English text; a string that is not ready gets a `//TODOLANG` marker.

## Animation

### How iOS expresses motion

- **Display** (`submodules/telegram-ios/submodules/Display/Source/ContainedViewLayoutTransition.swift`): `ContainedViewLayoutTransition` is `.immediate` or `.animated(duration:curve:)`, with curves `.linear`, `.easeInOut`, `.easeIn`, `.spring`, `.customSpring(mass: 5, stiffness: 900, damping:, initialVelocity:)`, `.custom(x1, y1, x2, y2)` and `.slide` (`.custom(0.33, 0.52, 0.25, 0.99)`). `CALayer.makeAnimation` in `CAAnimationUtils.swift` turns them into Core Animation.
- **ComponentFlow** (`submodules/telegram-ios/submodules/ComponentFlow/Source/Base/Transition.swift`): `ComponentTransition` with `.curve(duration:curve:)` and curves `easeInOut`, `easeIn`, `spring`, `linear`, `custom`, `bounce(stiffness:damping:)`. The bridge to Display maps `.customSpring` to `.spring` and `.bounce` to `.spring` (lossy).
- **Spring helpers**: `animateSpring(…)`/`springAnimation(…)` use a mass-5 spring (stiffness 900, damping 88 by default) whose whole settling time is compressed into the given duration.
- **Display-link motion**: `NavigationTransitionSpring` (push/pop), `ListViewAnimation`, `DisplayLinkAnimator` (linear only).

### What `.spring` really is

The fork's `makeAnimation` decides by duration (`CAAnimationUtils.swift`, the `kCAMediaTimingFunctionSpring` branch):

- **duration 0.5**: a `CASpringAnimation` with mass 3, stiffness 1000, damping 500 (ζ ≈ 4.6, overdamped), its own duration fixed at 0.5 s (iOS 26 swaps in mass 1, stiffness 555.027, damping 47.118).
- **duration 0.3832 on iOS 26** (within 1e-4): the mass 1, stiffness 555.027, damping 47.118 spring (ζ ≈ 1) played in that duration; the iOS 26 keyboard uses it.
- **any other duration**: a plain `CABasicAnimation` with the bezier `(0.380, 0.700, 0.125, 1.000)` over that duration. So the common `.animated(duration: 0.4, curve: .spring)` is a bezier, not a spring.
- Display-link code (`curve.solve(at:)`, `ListViewAnimation`) always samples the 0.5 s spring, so it can drift from layers animated with the same transition.

Our native port (`packages/LoomNative/Sources/LoomNative/Motion/CAAnimationUtils.swift`) always plays the 0.5 s mass-3 spring sped up to the duration, and its `ContainedViewLayoutTransitionCurve.easeOut.solve` samples ease-in-out. When matching iOS exactly, write the Loom curve from the table below instead of relying on `.spring`.

### Translation table

`d` is the iOS duration. Settling times are `CASpringAnimation.settlingDuration`, measured on macOS.

| iOS | Loom |
|---|---|
| `.animated(duration: d, curve: .easeInOut)`, `ComponentTransition.easeInOut(duration: d)` | `.animation(duration: d, curve: "easeInOut")` |
| `.easeIn` | `curve: "easeIn"` |
| `.linear` | `curve: "linear"` |
| `.custom(a, b, c, e)` | `curve: cubicBezier(a, b, c, e)` |
| `.slide` | `curve: cubicBezier(0.33, 0.52, 0.25, 0.99)` |
| `.spring` with `d == 0.5` | `.animation(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5, duration: 0.5)` (the soft spring of `softGrow`) |
| `.spring` with `d == 0.3832` (iOS 26 only) | `.animation(mass: 1, stiffness: 555.027, damping: 47.118, springDuration: 0.588, duration: 0.3832)`; on macOS prefer the classic 0.5 s row unless the design asks for the iOS 26 feel |
| `.spring` with any other `d` | `.animation(duration: d, curve: cubicBezier(0.38, 0.7, 0.125, 1))` |
| `animateSpring` / `.bounce` default (mass 5, stiffness 900, damping 88) over `d` | `.animation(mass: 5, stiffness: 900, damping: 88, springDuration: 0.856, duration: d)`; the `.bounce` transition plays this spring |
| the same spring with damping 104 (context menus, reaction bar) | `.animation(mass: 5, stiffness: 900, damping: 104, springDuration: 0.741, duration: d)` |
| `.customSpring(damping: 124, …)` (sheet after a drag) | `.animation(mass: 5, stiffness: 900, damping: 124, springDuration: 0.656, duration: d)` |
| `NavigationTransitionSpring(dampingRatio: z, response: r)`, `Spring(duration: r, bounce: b)` | `.animation(spring: r, bounce: 1 - z)`; Loom uses the same stiffness (2π/r)² and damping 2ζ√k |
| push/pop (`.noninteractive`, ζ 1, response 0.3) | `.animation(spring: 0.3, bounce: 0)` |
| swipe release (`.interactive`, ζ 0.85, response 0.3) | `.animation(spring: 0.3, bounce: 0.15)` (Loom's `"snappy"`) |
| `HighlightableButton`: alpha 0.4 on press, back to 1 over 0.2 ease-in-out | `.pressOpacity(0.4)`; macOS rows and buttons use `.pressScale`/`.pressColor` from the design guide |
| `.immediate` | no animation (assign outside `withAnimation`) |

For other spring constants, measure the settling time with `CASpringAnimation(keyPath:)` (`settlingDuration`) and pass it as `springDuration:` together with `duration: d`: Loom uses `springDuration` only when `duration` is given too, and without both it plays the physical spring for its own estimate and ignores `d`. Only the damping ratio shapes a spring compressed into a fixed duration.

### Common iOS timings

From the fork; use them as the reference for what iOS shows, then apply the macOS conventions ([design/README.md](loom/design/README.md), `loom docs design` "Motion"): macOS screens mostly use `animation(duration: 0.2, curve: "easeOut")` and shorter, subtler motion.

| Motion | iOS |
|---|---|
| Alert in / out | dim 0.3, container alpha 0.25, scale 0.8→1 on the mass-5 spring over 0.5 / alpha 0.3, scale 1→0.8 over 0.4 ease-in-out (`Display/Source/AlertControllerNode.swift`) |
| Context menu in / out | spring 0.42, damping 104, scale 0.01→1 and an additive y move; content fades 0.15 / 0.2 ease-in-out |
| Sheet present / dismiss | 0.5 `.spring` / 0.25 ease-in-out; a tap on the dim 0.3 |
| List insert / remove (ListView) | alpha 0.1 + scale 0.7→1 over 0.3 / scale to 0.001 over 0.3 |
| Bubble insert / remove | subnodes fade 0.2 / alpha and scale to 0.1 over 0.15 |
| Message send | 0.3 s; vertical `cubicBezier(0.199, 0.011, 0.279, 0.910)`, horizontal `cubicBezier(0.23, 1, 0.32, 1)` (`TelegramUI/Sources/ChatMessageTransitionNode.swift`) |
| Input panel and interface state | `.animated(duration: 0.4, curve: .spring)`, so the 0.38/0.7 bezier |
| Reaction bar | items wait `i × 0.06`, then scale 0.01→1 on the spring over 0.4 |

### Traps

- iOS `.spring` changes meaning with the duration (above). Slow Animations: iOS applies it as `speed` on every layer animation; here only the native port in LoomNative applies `NSView.animationDurationFactor()` (also as `speed`), and Loom documents ignore it.
- Display's `updateFrame`/`updateAlpha` start from the model value unless `beginWithCurrentState: true`; ComponentFlow's setters start from the presentation value. Loom always starts from what is on screen, so an interrupted iOS animation that jumps is not a behaviour to copy.
- iOS animates a text view's size in some places, which reflows text mid-flight; iOS's own rule is never to animate text size. Use `contentTransition` or move the text instead.
- Completion handlers: iOS completions fire with `false` when interrupted and can fire twice (`animateFrame`); logic that waits for "the animation finished" must be ported as state, not as a completion callback.
- Durations of display-link driven motion (`DisplayLinkAnimator`) ignore Slow Animations and use linear progress.

### Verifying motion

iOS's `AGENTS.md` judges animations from recorded frames with `tools/animation_sheet.py` (in the telegram-ios checkout). Here: record the Debug app or a lab, compare durations and overshoot with the iOS values above, and check both themes. A motion claim without frames or a lab number is unverified.

## Server flags and limits

- iOS reads flags with `XConfiguration.with(appConfiguration:)` from `AppConfiguration.data` JSON (numbers arrive as `Double`). Examples: `PremiumConfiguration` in `submodules/telegram-ios/submodules/AccountContext/Sources/Premium.swift`, `StarsSubscriptionConfiguration` in `AccountContext.swift`. Ours: `context.appConfiguration.data?["key"]`, `getBoolValue`, and the readers in `packages/TelegramContext/Sources/TelegramContext/PremiumLimitConfig.swift`. Use the same key, the same type conversion and the same default; a different default changes behaviour for accounts the server doesn't send the key to.
- Premium limits come from `UserLimitsConfiguration` in TelegramCore (`<key>_default` and `<key>_premium`), shared by both apps.
- **Killswitches are presence checks**: `ios_killswitch_*` keys disable a feature when the key has any value, `false` included. Porting one as a boolean inverts it. A macOS equivalent uses a `macos_killswitch_*` key (`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditVideoEditorLoomLibrary.swift` has one); never reuse an iOS killswitch name for macOS behaviour unless the server team says so.
- Debug-only switches (`ExperimentalUISettings`, Debug Settings toggles) are not product behaviour. Port the default path.

## Input and platform differences

- **Hover.** Everything clickable shows hover or press feedback (`onHover`, `pressScale`, `pressOpacity`, `pressColor`); tooltips for icon-only buttons.
- **Right click.** iOS long press menus become right-click menus: rows emit `menu(id)`, the document calls `ui.menu("event", items)`. Keep the long-press preview only where macOS has an equivalent (Quick Look style previews are rare).
- **Keyboard.** Esc closes modals and menus, Return confirms the primary action, arrows move selection in lists, ⌘F searches, ⌘W closes. Every action reachable by touch must be reachable by keyboard or menu. `on key(name, modifiers)` in a document.
- **Trackpad and mouse.** Swipe actions on rows become menu items or hover buttons; horizontal paging becomes arrows or `onSwipe`; pinch zoom and inertial scroll come from the system. Pull to refresh does not exist.
- **Windows.** The window resizes: layouts must work from the minimum width (check the split view's narrow mode) to very wide; text wraps rather than truncates where iOS assumed a phone width. Modals have a fixed width. There is no safe area or keyboard inset.
- **System services.** No haptics, no share sheet of iOS shape (use the macOS share menu), no camera roll (open panels and drag and drop), no background app refresh. Drag and drop of files onto the window is expected wherever iOS has an attach button.
- **Availability.** The deployment target is macOS 10.13: gate newer AppKit and Core Animation APIs with `#available` and a fallback, and check with the 10.13 build ([HOW_TO](HOW_TO.md#check-macos-1013-availability)). iOS code freely uses recent APIs whose macOS counterparts need macOS 14 or later (for example `CASpringAnimation(perceptualDuration:bounce:)` and SF Symbol effects).
- **Untrusted bytes.** If the iOS feature parses files, images, Lottie or other remote data in process, the port parses them in an XPC service ([START_HERE §10](START_HERE.md#10-untrusted-data-and-xpc-services)).
- **Accessibility.** VoiceOver labels and roles in the document; `submodules/telegram-ios/docs/accessibility/voiceover-inventory.md` lists what iOS announces.

## Logic porting checklist

- [ ] The state machine is written down before code: states, events, what each request does on success, failure, cancel and retry ([STATE_MACHINES.md](STATE_MACHINES.md)). iOS often spreads it over a controller, a node and closures; collect it in one place.
- [ ] Every signal subscription has an owner that disposes it ([swift/MemoryAndLifetimes.md](swift/MemoryAndLifetimes.md)). iOS `startStrict` asserts on a leaked disposable in DEBUG; `start` and `startStandalone` don't, so a missing dispose in iOS code is easy to copy.
- [ ] Main-thread assumptions: SwiftSignalKit's `Queue.async` runs inline when already on that queue, so `deliverOnMainQueue` from the main thread is synchronous. Code that depends on that ordering keeps depending on it here.
- [ ] Edge cases from the API, not from the iOS UI: empty lists, a peer that is deleted or restricted, channel versus group versus user, forum topics, monoforums, saved messages, secret chats, scheduled messages, anonymous admins, a frozen account, premium and non-premium, every error the method can return (`TelegramEngine` error enums list them).
- [ ] Server flags and limits read with the same keys, types and defaults ([above](#server-flags-and-limits)).
- [ ] Strings mapped ([Strings](#strings)); no English left in Swift.
- [ ] Platform strings: restriction reasons are matched per platform (`platform: "ios"` in iOS code). Use whatever the surrounding macOS code passes; don't copy iOS's value without checking.
- [ ] Input, windows and availability ([above](#input-and-platform-differences)).
- [ ] Performance and memory: work off the main thread, one Core Animation commit per frame, images decoded off the main thread, no unbounded caches ([START_HERE §8](START_HERE.md#8-performance-rules)).
- [ ] Tests written from the spec ([Don't port bugs](#dont-port-bugs)), plus a flow test for the screen.

## Don't port bugs

telegram-ios is a reference, not a specification. Before copying a behaviour:

1. **Check it against the API.** The TL schema (`submodules/telegram-ios/submodules/TelegramApi`), the method's documentation and the TelegramCore implementation say what the server accepts and returns. A UI that ignores an error case or a flag is not the spec.
2. **Check the product intent.** Telegram Desktop (`tdesktop`) and Android implement most features too; when iOS differs from both, iOS is probably wrong or newer. Ask the owner when the intent is unclear rather than guessing.
3. **Check the history.** `git -C submodules/telegram-ios log --oneline -5 -- <file>` and `git log -L` on the function show recent fixes; a fix that landed after our pin means the pinned code still has the bug. `submodules/telegram-ios/docs/chat-list/chat-list-controller.md` ends with a catalogue of known chat-list bugs.
4. **Check whether it is the default path.** Killswitches, Debug Settings toggles and v2 screens mean the code you read may not be what users see.
5. **Write the macOS test from the spec**, not from what iOS does: the expected values come from the API and the intent, so the test fails on an iOS bug carried over.
6. **Report shared bugs upstream.** A bug in TelegramCore is fixed in telegram-ios (read-only here); note it in the commit and tell the owner.

### Known iOS quirks

Found while writing this guide, at the pinned commit. Check that each still exists before relying on it.

| Where (in `submodules/telegram-ios`) | Quirk | What to do |
|---|---|---|
| `submodules/TelegramCore/Sources/State/UserLimitsConfiguration.swift`, `maxStoriesSuggestedReactions` | Falls back to `defaultValue.maxStoriesMonthlyCount`, a copy-paste default | Shared code: use the intended default in UI, report it |
| same file, `maxOwnedAITextStyles` | Falls back to `defaultValue.maxBotsCreated` | Same |
| `submodules/AccountContext/Sources/Premium.swift`, `minChannelWearGiftLevel` | Reads `channel_emoji_status_level_min`, the emoji status key | Confirm the right key before mirroring |
| `submodules/TelegramUI/Components/ChatList/ChatListV2Model/Sources/ChatListV2Switch.swift` | Killswitches are on for any value, `false` included | Port as a presence check |
| `submodules/ChatListUI/Sources/Node/ChatListNode.swift`, `ChatListNodeState ==` | Returns "not equal" when the found peers *are* equal, so every update re-diffs | Compare correctly |
| same file, the ⌘⌥1–9 shortcut | Reads `items[9 - index - 1]` after checking only `items.count > index`: out of bounds with fewer than 9 chats | Bound the index you read |
| `submodules/ChatListUI/Sources/ChatContextMenus.swift`, `archiveEnabled` | Requires `peerId == context.account.peerId` and `!isSavedMessages` together, so the item never shows | Derive the condition from the intent |
| `submodules/TelegramUI/Components/Stories/StoryContainerScreen/Sources/StoryItemSetContainerViewSendMessage.swift` | Premium gift options are always `[]` (`//TODO`), custom emoji availability is hard-coded `true` | Read the real values |
| `submodules/TelegramUI/Components/Chat/ChatSendStarsScreen/Sources/ChatSendStarsScreen.swift` | The live-stream privacy branch does nothing (`//TODO:release`) | Implement or leave out deliberately |
| `submodules/TelegramUI/Components/Chat/ChatMessageItemView/Sources/ChatMessageItemView.swift` | `//TODO:correct` on the poll max-voter computation | Compute from the poll results |
| `submodules/TelegramUI/Sources/ChatControllerNode.swift` | A hard-coded English "Secret Chats can send text…" string (`//TODOLANG`) | Add a key |
| `submodules/Display/Source/CAAnimationUtils.swift` | `.spring` is a spring only at 0.5 s; `animateFrame` can call its completion twice | Use the [translation table](#translation-table); port completions as state |

## Proving a port

- A flow test for the screen (`packages/LoomTelegram/Tests/LoomTelegramTests`), cases written from the spec ([HOW_TO](HOW_TO.md#write-a-flow-test-for-a-screen)).
- Day and night shots (`loom shot <id> out.png --scenario dark`) next to the iOS screenshots of the same state.
- For chat rows, the screen-lab corpus and golden frames; for motion, recorded frames or lab numbers.
- `tools/tgprecommit` before committing.
