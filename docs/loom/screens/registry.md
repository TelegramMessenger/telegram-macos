# Screen registry and app actions

A Loom screen is its `.loom` document plus its library. You no longer write a Swift factory, a tag enum or a `*Hooks` struct for it. There are two registries:

| Registry | Lives in | Replaces |
|---|---|---|
| `LoomScreenRegistry` + `LoomScreens.open/controller/modal` | `InputDataUI/LoomScreenRegistry.swift` | `public func XController(context, …) -> ViewController?` factories, `XEntryTag: ItemListItemTag` focus enums, `FeatureNavigationHooks.makeX` / `SettingsNavigationHooks.makeX` entries that only build a Loom screen |
| `AppActions` + `AppAction<Input, Output>` | `TelegramContext/AppActions.swift` | per-feature `enum XHook { static var open: ((Context) -> Void)? }` closures installed from `Telegram-Mac/packages-integration/hooks/*Install.swift` |

Reference migrations: `settings.privacy` (focus + hidden chats actions), `settings.blocked`, `sessions.websites` (cross-package, was `SettingsNavigationHooks.makeWebSessionsController`), `premium.lock` (modal, was `FeatureNavigationHooks.makePremiumLockModal`, opened from StarsUI and BoostUI).

## API

```swift
// in the package, once
LoomScreenRegistry.register("settings.privacy", bundle: .module, access: .app) { context, arguments in
    PrivacySecurityLoomLibrary.make(context: context, initialSettings: arguments.native("initialSettings"), twoStep: arguments.native("twoStep"))
}

// account-less screen, a template with placeholder names (feature.panel and FeaturePanel* do not exist); runs even when account == nil; arguments.context is optional
LoomScreenRegistry.registerAccountless("feature.panel", bundle: .module) { arguments in
    guard let request = arguments.native("request", as: FeaturePanelRequest.self) else { return nil }
    return FeaturePanelLoomLibrary.make(request: request)
}

// screen that also provides media, images, modal, meta, title, presentation, derived environment or post-create configure
LoomScreenRegistry.registerScreen("model.viewer", bundle: .module) { _, arguments in
    guard let request = arguments.native("request", as: ModelViewerRequest.self) else { return nil }
    let screen = ModelViewerLoomLibrary.make(request)
    return LoomScreenConfiguration(state: [...], libraries: screen.libraries, media: screen.media)
}

// account-backed screen that sets controller properties after creation (sectionControllers, sectionsBarFactory, analyticsContext, isEmbeddedPage, onDeinit, protection)
LoomScreenRegistry.registerScreen("settings.selectcolor.parent", bundle: .module, requiresAccount: true) { _, arguments in
    guard let context = arguments.context, let peer = arguments.native("peer", as: Peer.self) else { return nil }
    let parent = SelectColorParentLoomLibrary.make(context: context, peer: peer, callback: arguments.native("callback"))
    return LoomScreenConfiguration(
        libraries: parent.libraries,
        configure: { controller in
            guard let screen = controller as? LoomScreenController else { return }
            screen.sectionControllers = parent.controllers
            screen.sectionsBarFactory = parent.bar
        }
    )
}

// anyone, from any package
LoomScreens.open("settings.privacy", context: context, state: ["focus": .string("lockdown")])            // push or modal from meta
LoomScreens.open("sessions.websites", context: context, presentation: .push, navigation: navigation)    // a specific navigation
let controller = LoomScreens.controller("settings.blocked", context: context)                          // caller presents it
let lock = LoomScreens.modal("premium.lock", context: context)                                          // ModalViewController?
let loading = LoomScreens.controller("auth.loading", environment: environment)                         // account == nil
let viewer = LoomScreens.modal("model.viewer", environment: environment, native: ["request": request]) // ModalViewController? with account == nil
```

- `state` is the screen's initial slot values. Typed arguments become state values: a focus tag becomes `"focus": .string(<element id>)`, an id becomes `.string`/`.int`, a flag `.bool`.
- `native` is only for prefetched Swift values that can't be Loom values (an `AccountPrivacySettings` the caller already has, or an account-less screen's session/request/prompt). The library reads them with `arguments.native("key")` and must work without them when possible. Plugins and Loom can't pass them.
- Account-less screens: `LoomScreenRegistry.register(_:bundle:access:makeLibraries:)` requires an `AccountContextProtocol` when `makeLibraries` is provided. Screens that open with `account == nil` (auth steps, alerts, proxy, passcode lock, private call chrome, video editors, model preview, wallet authorization, LaTeX formula, desktop capture strip, about) register with `registerAccountless(_:bundle:access:makeLibraries:)` (libraries only) or `registerScreen(_:bundle:access:requiresAccount:make:)` (returning `LoomScreenConfiguration?` when they also supply `media`, `images`, `mediaMeasure`, `layers`, `modal`, `meta`, `title`, `presentation`, derived `environment`, or `configure`). Inside either closure, `arguments.account` holds the raw `AnyObject?` and `arguments.context` casts it to `(any AccountContextProtocol)?`. Callers without an account use `LoomScreens.controller(_:environment:account:state:native:...)` or `LoomScreens.modal(_:environment:account:state:native:...)` (`account` defaults to `nil`).
- `presentation`: `.automatic` (the default) shows a modal-meta screen as a modal and pushes anything else onto `navigation ?? context.bindings.rootNavigation()`. `.push` and `.modal` refuse the other kind and return nil.
- `access` (default `.app`): the lowest trust that may open the screen. `trust:` defaults to `.app` for Swift callers. A plugin or Dictator screen calls with its own trust, so app-only screens don't open from there. Register with `access: .user` only when a user plugin may open the screen.
- From Loom: `ui.open("settings.privacy", ["focus": "lockdown"], "push")`. Its trust is the calling screen's trust. `ui.push` still pushes a page of the same bundle that shares the caller's libraries. Use `ui.open` for a registered screen with its own libraries.
- Registration: each package has a `public enum <Feature>LoomScreens { public static func register() }` (the name follows the feature, not always the package: SettingsUI has `SettingsLoomScreens` in `SettingsLoomScreen.swift`). `installLoomScreens()` in `Telegram-Mac/packages-integration/hooks/AppActionsInstall.swift` calls it at startup. A package test that opens a screen registers it itself.

### App actions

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

## Recipe: migrate one screen

1. Find the factory: `grep -rn "func <Name>Controller\|LoomScreens.make(" packages/<Pkg>/Sources`. Read what it passes to `LoomScreens.make`: the source id, the libraries and their arguments, `state`, and `title`/`meta`/`media`/`images`/`modal`/`presentation` overrides.
   - If it runs with `account == nil` and only needs `libraries`, register it with `registerAccountless`.
   - If it also supplies `media`, `images`, `mediaMeasure`, `layers`, `title`, `modal:`, `presentation:`, `meta` overrides, a derived `environment`, or post-create controller setup (`sectionControllers`, `sectionsBarFactory`, `analyticsContext`, `isEmbeddedPage`, `onDeinit`, screen protection), register it with `registerScreen` returning a `LoomScreenConfiguration` and move post-create setup into `configure`. Pass `requiresAccount: true` when the screen requires an `AccountContextProtocol`.
2. Register it in `<Package>LoomScreens.register()`. Create that enum, and its call in `installLoomScreens()`, if the package has none yet. The `makeLibraries` or `make` closure replaces the old factory body. Map typed arguments to `arguments.state`/`arguments.native`.
3. Turn the focus tag into a string. The tag's `rawValue` is already the element id the `.loom` reveals (`state focus = ""`, `ui.reveal(focus)`). Callers pass `"focus": .string("<rawValue>")`. Delete the `…EntryTag` enum once nothing else uses it (`grep -rn <Tag> packages Telegram-Mac TelegramShare tools`).
4. Replace every call site (grep `packages`, `Telegram-Mac`, `TelegramShare`, `tools`):
   - a call that pushed or showed the result itself → `LoomScreens.open(id, context:, …)`, passing `navigation:` when it pushed onto a specific navigation;
   - a call that hands the controller on (search results, `presentController`, InAppLinks `controller = …`, lock modals kept in a variable) → `LoomScreens.controller(…)` or `LoomScreens.modal(…)`;
   - a `FeatureNavigationHooks`/`SettingsNavigationHooks` `makeX` entry that only built the screen → delete the hook var and its installer line, and call `LoomScreens.*` directly. The calling package no longer needs a dependency on the screen's package, so remove that dependency if nothing else uses it.
5. Replace `*Hook` static closures with app actions. Declare `AppAction` keys next to the screen, move each closure body into `installAppActions()`, change callers to `AppActions.perform(.key, context)` and delete the hook enum and its installer lines.
6. Delete the factory file and fix imports: callers need `import InputDataUI` (and `LoomCore` for `.string`). If you add a Swift file to `Telegram-Mac`, add it to `Telegram.xcodeproj` too: PBXBuildFile, PBXFileReference, group and Sources phase.
7. Update flow-test comments that name the old hook. Add the analytics id: it still comes from `meta analytics` or the screen id.
8. Typecheck every changed package and the app module (`tools/perflab/typecheck/tc.sh`; emit changed modules with `EMIT=1` first, with `-D DEBUG`). Commit with `git commit -- <paths>`.

Batch size: 5–10 screens per commit, grouped by package. A screen whose factory has extra logic (choosing between screens, waiting for data before opening, wrapping in a navigation) keeps a small helper in its package that calls `LoomScreens.controller`. Don't force it into the registry.

## Tests

`packages/InputDataUI/Tests/InputDataUITests/LoomScreenRegistryTests.swift` covers state passing, push vs modal, trust (`.user`/`.untrusted` cannot open `.app` screens), account-less screen library execution and configuration (`registerAccountless`, `registerScreen`, `LoomScreens.modal(..., environment:)`), the `ui.open` declaration and typed `AppActions` keys. The flow tests of the migrated screens (`PrivacySecurityFlowTests` and others in `packages/LoomTelegram/Tests/LoomTelegramTests`) test the `.loom` itself and don't change.
