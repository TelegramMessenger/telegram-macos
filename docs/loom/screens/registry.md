# Opening screens and app actions

A screen is known from its `.loom` document. Nothing registers it in Swift (`python3 -B tools/lint-screen-registrations --ci` enforces it).

| Entry point | Lives in | Use |
|---|---|---|
| `LoomScreens.open/present/controller/modal` | `InputDataUI/LoomScreenRegistry.swift` | Open any screen by id, from any package |
| `AppActions` + `AppAction<Input, Output>` | `TelegramContext/AppActions.swift` | Call code of another feature without importing it |

`LoomScreensPlugin` compiles a package's `Loom/` folder and writes `screens.json` beside it: each document's id, what it requires and the libraries it binds. `LoomScreenIndex` reads these manifests from the app's bundles, so a new document can be opened as soon as it is built.

## The document's header

```
title "Stats.Boosts"
requires account, peerId
meta presentation = modal ? "modal" : "push"
meta analytics = isGroup ? "group.boosts" : "channel.boosts"
meta analyticsPeer = "peerId"

state peerId = ""
state isGroup = false
state modal = false
```

- `requires account, slot` lists what the opener must pass. Without it the screen does not open and `LoomScreens.controller` returns nil. A screen that also works signed out leaves `account` out.
- `state` slots are the parameters. The document derives everything else from them.
- `meta` values can read those slots. They are evaluated once, from the opener's arguments ([screen metadata](../../../packages/Loom/Sources/LoomCompiler/Docs/screens.md#opening-a-screen)).

Metadata that replaces a Swift configuration:

| Key | Effect |
|---|---|
| `analyticsPeer = "slot"` | The screen's analytics context is captured for the peer in that slot |
| `sectionScreens = [["screen": id, …arguments]]` | The pages of a `meta sections` screen, in order |
| `avatarFont = 10` or `[20, 30]` | Placeholder letters of `peer:` images; the second size is for avatars of 60 points and more |
| `confirmLayout = "fullHeader"` | `ui.confirm` and `ui.choose` use the full-header alert |
| `host = "Module.ClassName"` | A new `LoomBoundLibrary` of that class serves the screen, as with a bound library |
| `layers = "callCamera"` | The hosted layers come from the factory of that name in `LoomScreenConfiguration.layerSources` |
| `barHeight = 0`, `backAnimation = "push"` | The navigation bar's height, and the animation of going back |
| `chromeBackground`, `footerListBackground = "card"` | The modal's chrome or its footer uses the card background |

## Opening it

```swift
LoomScreens.open("settings.privacy", context: context, state: ["focus": "lockdown"])
LoomScreens.open("sessions.websites", context: context, presentation: .push, navigation: navigation)
LoomScreens.present("premium.lock", context: context)
let controller = LoomScreens.controller("channel.booststats", context: context, native: ["peerId": peerId])
let loading = LoomScreens.controller("auth.loading", environment: environment)
```

- `state` holds the initial slot values.
- `native` takes Swift values. A `LoomValueConvertible` value (`PeerId`, `String`, `Bool`, numbers, arrays of them) becomes the slot with the same name. These names set up the host: `title`, `stickers`, `libraries`, `media`, `mediaMeasure`, `layers`, `images`, `hostText`, `presentation`, `avatarPeers` (peers whose `peer:` images may not be stored yet), `analyticsContext`, and `check` (a password check for the screen's secret field).
- A native value that conforms to `LoomScreenLibrary` is the live object behind the screen: a session, a player, a request. `bind` fills the configuration, `attach` gets the controller, `finish` the result and `close` the end of the screen. A library function reads it with `call.host()`. The screen keeps it alive, so an object that owns the screen must hold it weakly or pass closures instead.
- A library declared with `"binding": "Module.ClassName"` in `TelegramLibraries.json` names a `LoomBoundLibrary`. A document that imports it gets a new instance from the opener's arguments. When its `init?` returns nil, the screen does not open. The class must be top-level and not private, because it is found by name. A native object of the same class replaces it, and other native objects bind after it.
- A controller that the caller places itself, such as a native slot in another document, loads its view on first access to `view`: call `loadViewIfNeeded()` before reading `loomView` or calling `handle`, or the first events are lost.
- `presentation`: `.automatic` (the default) shows a modal-meta screen as a modal and pushes anything else onto `navigation ?? context.bindings.rootNavigation()`. `.push` and `.modal` refuse the other kind and return nil.
- `trust:` defaults to `.app` for Swift callers. A plugin or Dictator screen calls with its own trust, and app screens don't open from there.
- From Loom: `ui.open("settings.privacy", ["focus": "lockdown"], "push")`, with the calling screen's trust. `ui.push` pushes a page of the same or of another package; it shares the caller's libraries.

## App actions

```swift
// in the package that needs it (declares the key, never implements it)
public extension AppAction where Input == Void, Output == Void {
    static var hiddenChatsOpen: Self { .init("hiddenChats.open") }
}
public extension AppAction where Input == Void, Output == Signal<Bool, NoError> {
    static var hiddenChatsIsPrivate: Self { .init("hiddenChats.isPrivate") }
}

// call sites: typed, no strings
AppActions.perform(.hiddenChatsOpen, context)
AppActions.perform(.hiddenChatsIsPrivate, context) ?? .single(false)
AppActions.perform(.someActionWithInput, context, input)

// Telegram-Mac, installAppActions() in AppActionsInstall.swift: the one place handlers live
AppActions.register(.hiddenChatsOpen) { context, _ in … }
```

Name keys `<feature>.<verb>`. Keys must be computed `static var` in a constrained extension, because generic types can't have stored statics. `perform` returns nil when nothing is registered, so give a fallback (`?? .single(false)`).

## Recipe: move a screen's setup into its document

1. Write `requires` and turn each value the Swift setup computed into a `state` slot, a `func` or a `meta` expression.
2. Let callers pass plain values. Delete enums and structs that only carried them.
3. If a live object stays, make it a `LoomScreenLibrary` and pass it in `native`, or bind it to the library the document imports.
4. Replace factories and `makeX` hooks that only opened the screen with `LoomScreens.open`, `controller` or `modal`, and drop package dependencies that become unused.
5. Replace `*Hook` static closures with app actions. Declare the keys next to the screen and register the handlers in `installAppActions()`.
6. Run `python3 -B tools/lint-screen-registrations --ci`, `tools/tgcheck --changed` and the package's tests.

## Tests

`packages/InputDataUI/Tests/InputDataUITests/LoomScreenRegistryTests.swift` covers the index, requirements, state passing, live objects, push and modal, trust, the `ui.open` declaration and typed `AppActions` keys. A test adds a screen of its own through `LoomScreenIndex.added`.
