# Skin architecture

This page is the contract between Telegram's screens and every skin, on every platform. Read it before you add a skin, a contract or a surface a skin can change. The engine's model and pipeline is `loom docs skins` ([skins.md](../../../packages/Loom/Sources/LoomCompiler/Docs/skins.md)); Telegram's fields, tokens, palette keys and agent tools are `loom docs telegram-skins` ([skins.md](../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/skins.md)); the step-by-step guide is [authoring.md](authoring.md); the contract list is [contracts.json](../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/contracts.json).

Owner decision, 2026-12-16: no `if flat / titled / boxed` in core screens. A skin replaces components and brings a theme. Core screens hold the logic and stay platform-neutral, so one client can carry a skin for each platform (macOS, Telegram Desktop, Windows, Linux, iOS) without touching them.

## 1. Layers

```
core screen (.loom)      logic, state, data, events; composes contract components; reads tokens
      │  props in, events out
contract component       a named, versioned API: parameters, events, accessibility, sizes the host reads
      │  resolved at compile time: skin → parent skins → built-in default
skin implementation      layout and markup only (presentation)
      │
theme                    tokens (sizes, radii, fonts, motion), palette, icon colour roles, icon drawings
      │
host (Swift)             shows the document; passes window facts; performs side effects
```

| Layer | Owns | Never does |
|---|---|---|
| Core screen | State machines, validation, text assembly, sorting, filtering, data, side effects through libraries | Read the skin's id, branch on a skin, tint an icon for one skin |
| Contract component | Its parameters, events, element ids, accessibility roles and the sizes the host measures | Call a library, read app data, hold business state |
| Skin | Tokens, palette, icon roles and icons, component implementations, its own added screens (drawer) | Change logic, add host events, change a locked screen beyond its protected contracts |
| Host | Window facts (`windowControlsInset`, whether the window draws its own title bar), measured sizes, navigation, network, alerts | Contain skin logic: no `if skin == …`, no `LoomSkinHost.<switch>` |

## 2. Contracts

A contract is a component in the Telegram prelude that core screens call by name. Its built-in implementation is the default; a skin replaces it.

### Where they live
- `packages/LoomTelegram/Sources/LoomTelegram/Resources/contracts.json` lists every contract: one entry per component. It is the one place a skin author reads to see what can be replaced.
- The built-in implementation of each contract is in the prelude module of its family: `Resources/families/<family>.loom`, or `prelude.loom` (the core) for the core families and for a contract a core component calls. `tools/loom/split-prelude.py` places every declaration ([prelude.md](../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.md#where-components-live)). Names stay global, and the compiler loads only the families a document names. The composer (`LoomSkinComposer`, in the engine) checks every implementation against its entry: the signature up to `{` token for token, then a probe `Name(sample)` compiled at user trust, which must emit only the listed events with the listed arities and carry the listed ids and roles.
- `loom skin-contracts --markdown` prints the list as a table for authors.

### What an entry holds

```json
"ModalFooter": {
  "family": "modal", "version": 1,
  "summary": "The bottom bar of a modal: the accept button, an optional extra icon button and a cancel button",
  "parameters": ["f", "width", "cancel = \"\""],
  "events": {"accept": [0], "cancel": [0], "extra": [0]},
  "ids": ["modal.footer", "modal.accept"],
  "roles": ["button"],
  "sizes": {"modal.footer": {"height": "f.height"}},
  "protected": true,
  "sample": {"f": {"height": 56, "accept": "Save", "enabled": true, "…": "…"}, "width": 400}
}
```

- **parameters**: names and defaults, in order. Props are platform-neutral values (strings, numbers, booleans, lists, records). No AppKit or UIKit concept appears in a prop: a colour is a theme key (`"accent"`), an image is a theme image key, a size is points.
- **events**: name to the list of accepted argument counts. A skin implementation may emit a subset; it may not emit an event that isn't listed. Core screens handle every listed event.
- **ids** and **roles**: element ids the host, tests and automation find (`modal.accept`), and VoiceOver roles the component must expose. Accessibility is part of the contract, not decoration. The composer compares the ids literally with what the probe built from `sample` renders, so an id that comes from a parameter is listed with the sample's value (`"header-more"`, `peerHeader:action:0:message:shape`), never as a placeholder (`<id>`), or every implementation fails. A skinned screen must also keep every constant id of its bundled document; an id picked by a condition (`.id(glass ? "date-glass" : "date-service")`) is not constant, so the screen fails that check and falls back to the bundled document ("screen contract changed" in the log). Give each `if` branch its own literal `.id`. The runtime also checks every constant element ID in the bundled screen, including IDs inside nested components. Preserve each ID on its corresponding control when changing the layout. A standalone skin shot can pass even when the app falls back. Check the served screen in an isolated Debug app (`TG_ISOLATED_PROFILE=<name>`) with `tools/tgdev` and look for `origin=userPrelude` or a fallback in the log.
- **sizes**: element sizes the host or the calling screen relies on, as expressions over the parameters. The contract tests assert them.
- **protected**: whether an official skin may restyle this component inside protected screens (section 7).
- **sample**: props for the contract tests and golden shots.

### Versioning
- Each contract has an integer `version`. Adding an optional parameter with a default, a new allowed event the core already handles, or a new optional id keeps the version. Removing or renaming a parameter, changing its meaning, a new required id, role or size, or a new event a skin must emit raises it. An implementation repeats the contract's parameter list exactly, so one written before a parameter was added falls back ("Keep the contract's parameters and defaults exactly") until it adds the parameter; update the official skins, `skins/mcp-session.py`, the Swift test fixtures and the examples in the skin docs in the same change.
- `let contractsVersion` in the prelude is the version of the whole set, raised whenever any contract's version is.
- A skin names the version of every contract it implements (`manifest.contracts`). An implementation written for another version is skipped, and that component falls back (section 6). Old skins keep working, minus the components whose contract changed.

### Granularity
A contract is the smallest piece a platform designs differently: a modal footer, an alert's option list, a header panel strip, a composer bar state, a chat row's preview. Too coarse (a whole screen) and the skin copies logic; too fine (a single text) and the core keeps branching. When a screen has an `if` that only a skin would need, it is missing a contract.

When skins choose between arrangements that the core lays out (where a strip docks, which presentation a page uses), the contract passes the choice to one slot as an argument: the built-in calls `slot page(false) {}`, a skin calls `slot page(tabbed) {}`, and the screen fills `slot page(footer) { Page(footer: footer) }`. A caller can only fill slots that the built-in implementation declares, so a named slot that the built-in never reaches (`slot bottom`) fails with "unknown slot". `PickerPacksDock` is an example. A `slot name(args) { }` written directly in another component call's trailing block is read as a fill of that call ("slot parameters must be names"); put the declaration inside a stack or a folded `if true { … }` (`AccountCover` does this around `AccountSummaryRow`).

## 3. Skin packages

A skin is a source-only UTF-8 JSON package (`.tgskin`). Its source is the folder `skins/<id>/`, the only form people and agents edit and review:

| File | Holds |
|---|---|
| `manifest.json` | `formatVersion` and the manifest: id, name, author, `platforms` (or legacy `platform`), version, `extends` or `abstract`, build and Loom ranges |
| `theme.json`, `theme@<target>.json` | `icons` (icon colour roles) and `slots`, plus optional per-platform or per-form-factor overrides |
| `style.json`, `style@<target>.json` | Tokens, titlebar, presentations, motion and the window keys (`menu`, `scrollbar`, `wallpaper`, `sidebar`, …), plus optional per-target overrides |
| `palette.json`, `palette@<target>.json` | Colours with day and night side by side, `{"accent": {"day": "#168ACD", "night": "#6AB3F3"}}`: `loom` is the Loom palette (`style.day`/`style.night`), `native` the app palette (`style.palette`), plus optional per-target overrides |
| `components/<Contract>.loom`, `components@<target>/<Contract>.loom` | One component per file, named after the contract it implements; optional per-platform or per-form-factor variants (`<target>` is `macos`, `ios`, `android`, `linux`, `windows`, `web`, `desktop`, or `mobile`) |
| `icons/*.svg`, `icons@<target>/*.svg` | Optional icon drawings and per-target icon overrides |
| `<screen>.loom`, `replacements/<id>.loom` | Added screens (`drawer.loom` is the screen `drawer`) and replacements; `.test.loom` and `.mock.*` stay out of the package |

`skins/pack.py <folder>` assembles the package: the manifest's `contracts` map comes from the files in `components/` and `components@<target>/` with each contract's version from `contracts.json` (a `contracts` entry in `manifest.json` pins a different version). Per-target files pack under top-level `"variants": {"<target>": {…}}`. `pack.py --check` refuses an unformatted source: CRLF, tabs, trailing spaces, a missing final newline, double blank lines, a line indented less than its bracket depth, a one-line source over 200 characters, a component file that doesn't hold exactly one component named after the file, or a contract whose signature differs across variants. The check requires a current checkout CLI. If it is stale, run `tools/loom/loom --print-bin-path` to rebuild it. The check packs the skin and the official skins it extends and runs `tools/loom/loom skin-check` on the result for every platform declared in `manifest.platforms`: the app's skin compiler and its validation of the reply, at the build in `Telegram-Mac/Info.plist` and with official limits for folders in `skins/` (user limits elsewhere). Anything the app would refuse at launch (an unknown token, style field, presentation screen or theme key, an out-of-range value, too many icons) or skip (a component that doesn't compile, a broken icon) fails with the app's own message. Add a new key to `LoomSkinPackage.validate` and `LoomSkinCompiler.checkStyle` in the same change as the skin that uses it. A one-file `skin.json` (older and third-party skins) still packs; `skins/split.py <folder>` turns it into the folder layout and refuses unless the result packs to the same bytes.

The archives are build products, never committed: the app target's "Pack Official Skins" phase and `buildbox/build-mac.sh` run `pack.py --official`, which writes `skins/OfficialSkins/<id>.tgskin` for every folder, rewrites only changed archives and drops their stale `.sig`. CI signs them after packing (`loom-publish.py sign-skins`). The in-app editor exports a skin as this folder (`loom_skin_export` returns the files by relative path) and imports a folder or a `.tgskin`.

### Format 2

```json
{
  "formatVersion": 2,
  "manifest": {
    "id": "tdesktop", "name": "Telegram Desktop", "author": "Telegram",
    "platforms": ["macos", "linux", "windows"],
    "version": "7.0.0",
    "extends": "desktop-base",
    "contracts": {"ModalFooter": 1, "ModalHeader": 1, "AlertActions": 1},
    "minimumBuild": 0, "maximumBuild": 99999999,
    "minimumLoom": 9, "maximumLoom": 10
  },
  "style": {"tokens": {}, "day": {}, "night": {}, "palette": {}},
  "theme": {"icons": {"chat_header_translate": "accentIcon"}},
  "icons": {"Icon_SearchField": "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"12\" height=\"12\">…</svg>"},
  "components": {"ModalFooter": "component ModalFooter(f, width, cancel = \"\") { … }"},
  "variants": {
    "desktop": {"style": {"tokens": {"cardCornerRadius": 10}}, "components": {}},
    "linux": {"style": {"tokens": {"cardCornerRadius": 8}}}
  },
  "screens": {"drawer": "…"},
  "slots": {"chatList.leading": "drawer"}
}
```

| Field | Rule |
|---|---|
| `platforms` | Non-empty list of unique supported platforms from `macos`, `ios`, `android`, `linux`, `windows`, `web`. Legacy `platform` (`macos`, `ios`, `android`, `linux`, `windows`, `web`, or `any` for all six) still loads when `platforms` is absent. The app refuses skins that don't declare the host platform and the skin picker hides them |
| `variants` | Optional map keyed by platform (`macos`, `ios`, `android`, `linux`, `windows`, `web`) or form factor (`desktop` for `macos`/`linux`/`windows`/`web`; `mobile` for `ios`/`android`). Each entry may carry `style`, `theme`, `slots`, `components`, and `icons` overrides. Contracts stay identical across variants (same signature, events, IDs, roles); a contract whose signature differs across variants is refused |
| `version` | Semantic version of the design. Format 1's integer `N` reads as `N.0.0` |
| `extends` | Optional parent skin id (section 5) |
| `contracts` | The contract version of every component in `components` |
| `minimumBuild`…`maximumBuild`, `minimumLoom`…`maximumLoom` | Inclusive app build and Loom document format ranges |
| `style` | Tokens, Loom palette (`day`, `night`), native palette (`palette`) and the window keys (`titlebar`, `menu`, `scrollbar`, `wallpaper`, `sidebar`, …) documented in skins.md |
| `theme.icons` | Icon colour roles (section 8) |
| `icons` | Icon drawings: one SVG source per app icon name, packed from the folder's `icons/*.svg` (section 8) |
| `components` | Contract implementations; also the older restricted wrappers of non-contract prelude components (`Row`, `SectionGap`) |
| `screens`, `slots`, `replacements`, `assets` | Unchanged from format 1 |

Format 1 packages still load: a missing platform is `macos`, a missing `contracts` map means the package implements no contract, and the format 1 `style` switches (`chatHeader.panels`, `composer.panels`, `chatListButtons`, `modal`, `tabBar`) are read as deprecated aliases that turn on the matching official base skin's components (section 10).

### Limits
2 MiB per package, 128 KiB per source, 32 screens, 176 components, 32 assets, 64 icons (32 KiB per SVG, 512 KiB in all), 176 contract versions in the manifest, and 512 KiB of resolved component text added to the prelude. An official layer (bundled or signed) may implement up to 2048 components and add up to 2 MiB, and carry up to 512 icons (1.5 MiB of SVG). The whole resolved prelude stays under 3 MiB (`LoomCompilerXPCInterface.maximumPreludeBytes`), which also bounds every screen compile request. Inheritance counts each package on its own.

## 4. Presentation only

A skin implements presentation. The compiler (`LoomCompilerXPC`, out of process) enforces it on every component implementation:
- One `component` with the contract's name and exactly its parameters and defaults. No `state`, `on`, `func`, `import`, `meta` or root views in the source.
- No library calls: the component compiles with no libraries, so `chatHeader.x()` or `skin.open()` fail. No `source`, no `store`, no timers.
- `emit` only the contract's events, with the listed argument counts. Taps, links and keys become events; the core screen performs the side effect.
- Presentational UI state only: hover, press, expansion and animation through modifiers (`.hover`, `.pressOpacity`, `.animation`, `.transition`). Business state stays in the core screen.
- No text input controls, no unsupported media (the same `LoomSandboxViews` profile as skin screens), bounded size.
- The contract's ids and roles must be present.
- Colours are theme roles (`.accent`, `.card`) or literals. A literal can name both themes, `"#37A1DE|#429BDB"` (day, then night). A string naming a key the theme lacks draws nothing, with no warning: `Rect().background("chatBadge")` drew nothing in `loom shot` even with `LOOM_SKIN_SOURCE=skins/tdesktop`, so check new colours in a shot.

A skin's own added screens (`screens`) may still `import skin` for the drawer capabilities in skins.md; component implementations may not.

### Text fields: a host slot
A text input is a native control, so a skin never contains one. The field's look is a contract with a slot instead: `FieldFrame(counter, over)` draws the padding, the character counter and any frame or fill a design wants, and the native `TextField` arrives as its `content`. The prelude's input rows (`InputRow`, `SecretInputRow`) place the input in that slot, so a skin restyles every form field without touching input behaviour (focus, secure entry, limits, prefixes). Core screens that still build a raw `TextField` move to an input row, or put their field inside `FieldFrame` until the row covers their case. The field's own fill and placeholder are `TextFieldFrame`'s: callers pass `placeholder:` and `filled:` and fill `slot input(fill, hint)` with the field (`PlainTextInput(…, placeholder: hint, fill: fill)`, or `TextField(hint).background(fill)` in the prelude). The built-in passes `"surface"` and the placeholder; an underlined design passes `"#00000000"`, and a floating label (tdesktop) passes `""` and draws `placeholder` itself, moving it up when `focused || filled`. A field in a list of fields whose hint stays inside it (poll options, checklist tasks) passes `inline: true`, so such a design passes the placeholder through and keeps only its line. `RichInputRow` and the poll editors go through `TextFieldFrame` too. A text field reads a theme key the theme lacks (Telegram's theme has no `clear`) as `surface`, so no fill needs the transparent literal. `SearchField` and `CodeField` draw their own chrome in the engine today; they become host slots the same way once the engine can draw them without chrome. A token field's frame is `TokenFieldFrame` and its tokens are `TokenFieldTokens(tokens, failed)`: the built-in passes the tokens to the native field through `slot input(native)`, while a skin draws its own chips (tdesktop: grey pills with the userpic, accent with a ✕ on hover, a click removes) in a `Wrap` and passes `[]`, placing the input last with `frame(minWidth:).fillWidth()` so it takes the rest of the row; Backspace at the start of the empty input then removes the last token. The native control in a slot stacks above Loom drawing and ignores its Loom ancestors' opacity, so an implementation can't hide it with opacity or z-order; keep it in the same place in the tree in every state (moving it between branches recreates it and drops focus) and change only its frame.

For user-authored text that must export with the same glyph positions as a native editor, keep the typography and geometry in the document. Use `LoomLayoutPlan` for the input metrics, register `LoomTextKitParagraph.layout(size:)` with `LoomHostText` and pass the spans to a contract. Supply the document origin to `LoomLayerSnapshot.render(_:in:at:)`. Translating the context first can shift color emoji at fractional origins. Compare exported pixels at 1× and 2×.

## 5. Inheritance and resolution

```
built-in defaults (prelude)       ◀── parent skin (base → form factor → platform) ◀── skin (base → form factor → platform)
```

Most-specific-first resolution for any component, token, colour, theme role, slot or icon:

```
platform  →  form factor (desktop / mobile)  →  base  →  parent skin  →  built-in default
```

- The host supplies `(platform, formFactor)` to the skin resolver (`desktop` for `macos`, `linux`, `windows`, `web`; `mobile` for `ios`, `android`). Core documents never branch on platform; only skin variants do.
- Every skin in the `extends` chain must declare support for the target platform. See `skins/examples/adaptive/` for a sample multi-platform skin with `desktop`, `mobile`, and `linux` variants.
- A skin names at most one parent in `manifest.extends`. The chain is explicit, at most 4 deep, without cycles, and every ancestor must be an official skin bundled with the app or an installed package supporting the same platform.
- **Tokens and colours cascade by key**: the parent's `style`, then the child's on top (`null` removes a key and inherits the default again). Window keys (`menu`, `scrollbar`, `wallpaper`) merge the same way.
- **Components resolve by name**: the skin's implementation, else the nearest ancestor's, else the built-in default.
- **`BuiltIn()`** inside an implementation is the next implementation down the chain (the parent's, or the default), so a skin can wrap or reuse its parent: `if f.subtitle != "" { BuiltIn() } else { … }`.
- **Callers' modifiers land on the implementation's root.** An implementation rooted in an `if` whose condition doesn't fold at the call site, or whose branch is `BuiltIn()`, can lose the caller's `.id`, `.onTap` and `.frame` (the screen's tests then report missing ids or views of no size). Keep one root view per branch, shaped like the parent's implementation, or wrap the `if` in a `ZStack`.
- **Screens and slots** belong to the package that declares them; a child may rebind a slot to its own screen.
- Resolution happens once, when the skin compiles: the result is one prelude text (the built-in prelude with each ancestor's components, root first, then the skin's, appended inside the family module that declares the component), and the skin's `style` merged down the chain. Nothing is looked up at run time. Only the families a skin changes are parsed again, and a screen recompiles with the skin only when it uses a component or a token the skin changes.

### Contract inheritance

An entry with a `base` keeps its own public signature, version and sample. For example, the following fields belong to `RichEditorButton`.

```json
{
  "base": "Button",
  "variant": "editor",
  "map": {"w": "width", "h": "height"}
}
```

The prelude generates the call to the base once. The map renames arguments from child to parent. Other arguments keep their names, and omitted optional arguments use the parent's defaults. Set `content` to true to pass a trailing content block. The parent declares its choices in `allowedValues.variant`. Both ends must have the same protection. Missing parents, cycles and ambiguous mappings fail validation.

Write `components/Button.loom` as `component Button(…)` to restyle the whole group. Core documents call `ActionButton(title: title, variant: .inline)` because Loom reserves `Button` for the native control. The registry's `component` field supplies that spelling. Use literal variants so the compiler folds the branch before applying caller modifiers. A derived contract has no separate family file. An explicit override of `RichEditorButton` in the skin chain wins over the forwarding call, including in older skins. Without one, the call uses the resolved `Button`. The same rule applies at each level. `loom_skin_contracts` lists the path, immediate children and effective owner.

## 6. Compile, cache and fallback

### Compile
1. The app reads the package and its ancestors' bytes and hands them to `LoomCompilerXPC` (`compileSkin`). Nothing in the package is parsed in the app.
2. The service validates the manifest (format, platform, ranges, ids, contract versions) and the style. These are the only whole-package failures: an incompatible or malformed package is refused with a reason and the app stays on its current skin.
3. Each ancestor resolves first, then each component of the skin, one at a time: parse, signature, contract version, presentation rules, a probe compile with the contract's sample props, events, ids and roles. A failure is recorded in `failures` as `component.<Name>` with the reason, and the component stays at the ancestor's or the built-in implementation. The probe adds one component to the parsed prelude instead of parsing the whole prelude again. In the app, official layers skip the probe: `tools/skins/verify` ran it before the package was signed. Imported layers are always probed.
4. Added screens and replacements compile the same way, each on its own (format 1 rules).
5. Icons compile layer by layer, root first, one at a time (`LoomSkinIcons`, in the engine): the SVG is parsed with `LoomSVG` under `VectorLimits.skinIcon` and its size checked. A failure is recorded as `icon.<name>` and the name keeps the ancestor's drawing or the bundled one. Too many icons, too much SVG or an invalid name refuse the package.
6. The reply holds the resolved prelude, the merged style and theme, the compiled screens, the icons as one vector table (`LoomVectorTable` bytes, at most 2 MiB) and the failures. The app decodes the table with the same limits; it never sees SVG.

### Apply and cache
- The resolved prelude becomes `LoomScreenResolver.Skin.prelude`. The user prelude worker (`LoomUserPrelude`) recompiles every served screen that may be skinned (section 7) with it, off the main thread, two at a time, open screens first, in LoomCompileService, and keeps the bytes in `Caches/…/Loom Prelude/` keyed by the ABI, the prelude's hash and the screen source. Switching skins compiles once; switching back is a cache hit.
- A switch never shows a half-skinned window. Before a newly selected skin activates, `LoomUserPrelude.prepare(skin, within:)` reads or compiles the open screens' copies on up to four workers (`TelegramSkins.preparationBudget`, 1.5 s), while the window keeps the current look; then the skin, its theme and those copies apply together. The user prelude keeps the screen tables of the last three skins in memory, so switching back to one of them (or to Built-in and back) is skinned on the first resolve, and `TelegramSkins` keeps the last two compiled packages, checked against the layers' hashes, so a revert skips `compileSkin`. Each compiled skin is kept on disk in its own signed launch cache (`<domain>.<id>.launch`), so a later switch reads it instead of calling `compileSkin`. Twenty seconds after a skinned launch, and whenever the skins catalog opens, `TelegramSkins` warms the other installed skins at utility priority. It compiles any skin missing from that cache and prepares the screens open at the time. Preparation fills only the screens the skin's table lacks, so the first switch to a warmed skin is skinned on the first resolve. The compile service runs each request on its own thread, so the four preparation workers compile in parallel.
- At launch the selected skin is restored synchronously from its signed launch cache before the first window, and the user prelude restores its signed launch index, so the first frame is skinned. In Debug, where every rebuild changes the ABI stamp, the last build's package and index are still used (`TelegramSkins.restoresStaleLaunchPackage`, `LoomUserPrelude.restoresStaleLaunchIndex`); the skin is compiled again one second after launch and the warm-up swaps each screen in place. Without a usable cache, `TelegramSkins.launchPackage` tries the next source in this order:
  - For isolated Debug runs, keep the XPC service signatures and their sandbox entitlements. A build with code signing disabled can report `Skin too large or compiler unavailable` even for a small, valid archive. Check the compiler service launch log and the signature of the embedded `LoomCompileService.xpc` before changing the skin.
  - An official skin comes precompiled in the bundle. In Debug the "Pack Official Skins" phase runs `pack.py --official --compiled`, which calls `loom skin-check --emit` and writes `OfficialSkins/<id>.compiled`. That file is restored only when its build, Loom format, prelude digest and layer hashes match the running app. The phase uses the Loom CLI only when it is already up to date, never rebuilding it (`LOOM_CLI_NO_BUILD`), and skips with a warning otherwise.
  - Any other skin, an imported one included, is compiled before the window shows. `install` starts the compile early, and `launch` waits at most `launchCompileBudget` (1 s).
  - When that wait runs out, the last good package from the stale cache shows until the compile lands.
  - `screen-lab --skin-switch-bench --bundled <file> --build <n>` measures the bundled restore.
- Until a screen is warm it shows its served document; when the copy arrives, the open screen reloads in place and keeps its state.
- A screen whose recompile fails, breaks its state contract or uses a refused function shows its served document (`.userPreludeFallback`), alone.
- Built-in has no prelude: nothing compiles, nothing is cached, and `resolve` returns the served document.

### The rule
A bad skin never breaks a screen. A broken component falls back to its parent and then the default; a broken screen recompile falls back to the served screen; a broken package leaves the current skin in place; ⌘⌥⇧R and `-ResetSkin` restore Built-in.

## 7. Trust

| Skin | Where it comes from | Reaches |
|---|---|---|
| Official | Bundled in `OfficialSkins/` or delivered on the signed channel, Ed25519-signed with the `loom_macos` key (payload `Telegram macOS Official Skin v1\0` + bytes; the platform is inside the bytes) | Every screen that isn't `meta sensitive`, protected (`LoomSkinPolicy.isProtected`) and locked (`LocalAgentActionDispatcher.isLockedScreen`) ones included, with its whole look while every layer of the chain is official. With an imported layer in the chain, protected and locked screens take only the official layers' contracts marked `protected` |
| Imported | A user file or an agent draft | Unprotected, unlocked, non-sensitive screens. Restricted drawer capabilities |

- `meta sensitive` documents never take a skin, official or not.
- Locked screens (sign-in, passcode, proxy, recovery, payments, wallet, privacy, confirmation alerts and toasts; the screens an agent may not edit) refuse every change to their source: overrides, user components, agent edits, skin replacements and slots. For a skin they are protected screens (`LoomScreenResolver.Skin.takesOnlyProtectedComponents`), so the tdesktop toast and alerts draw tdesktop's components while their logic stays the bundled one.
- Protected and locked screens compile with the protected prelude, and the chain decides what it holds. The app marks each layer it hands LoomCompilerXPC official or imported: official only when its id names a package in the app's `OfficialSkins/` and the bytes are read from there (signature checked; `TelegramSkins.isOfficial`). An import can't take an official id, so no manifest can claim it. When every layer is official, the protected prelude is the skin's whole prelude (its tokens and every implementation, the same `LoomPreludeText` as the ordinary one, so the worker compiles and caches those screens like the rest), and `LoomSkinHost.official` gives them the skin's palette, icons, tokens and chat metrics: Settings → Updates, privacy and the alerts look like the rest of the skin. With an imported layer anywhere in the chain, the protected prelude is the built-in prelude plus only the official layers' `protected` implementations, with no token or style change; the worker keys its cache by that prelude, and the screens keep the built-in palette (`LoomSkinHost.unskinned`) and the bundled icons, so a protected implementation draws its colours as `"#day|#night"` literals; a theme key only the skin defines falls back to the built-in key it derives from (`LoomSkinThemeKeys.derived`).
- An entirely official chain preserves the served screen’s sensitive library calls during compilation and execution, including on protected and locked screens. A newly introduced sensitive function causes a fallback. Local overrides and imported skins retain the restricted libraries.
- What keeps the logic out of reach: the prelude adds components only; every implementation passed the presentation rules and its contract's events, ids and roles (section 4); only official layers implement `protected` contracts; the recompiled screen must keep the bundled one's state, libraries and screen contract or the bundled one shows; and gate 3 runs each protected screen's tests with each official skin's protected prelude.
- A protected implementation that calls an unprotected contract (an alert option row calling `BoxCheckbox`) gets the built-in one inside protected screens. Draw what it needs inline, or mark the inner contract `protected` too.
- Only official layers implement `protected` contracts; the composer refuses an imported layer's implementation and lists it in `failures`. An imported child of an official parent keeps the parent's protected implementations everywhere.
- A package that claims to be official without a valid signature is treated as imported.
- Sensitive screens keep the bundled icon drawings under any skin; protected and locked ones keep them unless every layer of the chain is official (section 8).
- The modal chrome (`modal.chrome`) frames protected screens, so it is protected too: it compiles with the protected prelude, and around a protected or locked screen it takes the skin's chrome, its `modalCornerRadius` and its `toast` timing only from an official chain (`LoomSkinHost.styles(screen:)`).

## 8. Theme and icons

Activating a skin with colours selects its theme and saves the previous theme in the account preferences. Appearance lists the active skin’s available day and night variants first. Choosing another theme keeps the components, fonts, layout, motion and icons. The chosen theme supplies the colours and wallpaper. Removing the skin restores the saved theme, even after switching skins or restarting. A skin without a palette leaves the user’s theme in place.

Use palette roles in components, including for hover states, selections and bubble text. The skin’s own colours apply only while its theme is selected. A custom chat wallpaper takes precedence over the skin’s default wallpaper.

- `style.palette` recolours the native palette (bubbles, text, lists); `style.day`/`style.night` recolour Loom theme keys.
- `theme.icons` maps an icon key of `TelegramIconsTheme` to a colour role, a palette key from `LoomSkinTheme.roles` such as `accentIcon`, `grayIcon`, `accent`, `text`, `redUI` (`"chat_header_translate": "accent"`). The XPC compiler refuses any other role. `ThemeIconRoles.apply` accepts roles only for icons drawn from one asset with one tint. Generated composites (settings tiles, poll marks) keep their recipe.
- Applying a skin sets `ThemeIconRoles` and regenerates the theme's icons through the existing pipeline (`TelegramTheme/Appearance.swift`, `generateIcons`), so every place that shows the icon gets the skin's colour. Documents never tint an icon for one skin.
- `icons` replaces an icon's drawing. The key is the app's name for the icon: an asset name (`Icon_SearchField`), a `TelegramIconsTheme` key (`composeNewChat`), a menu glyph (`menu_copy`) or a system symbol a document names (`gearshape`). The value is an SVG, validated and turned into vectors in LoomCompilerXPC (section 6); the app receives the bounded vector table only.
- Resolution, when the skin has icons (`TelegramVectorIcons.apply(skin:)` through `ThemeIconRoles.apply(_:icons:)`): `TelegramVectorIcons.image(named:)`, the route of `TelegramThemeHooks.image` and of vector-table `NSImage` lookups, returns the skin's drawing first, then the bundled one. Theme icon keys take the skin's drawing for that key, else for the asset the recipe uses, then the recipe's tint or role. Icons render lazily on whichever thread first asks, so a theme generated with a skin draws each icon inside `TelegramVectorIcons.drawing(with:)`: its asset lookups see that skin's set even when the first request comes from inside a `bundled { }` scope (a protected screen's resolver), and an asset-named drawing reaches every recipe the way a key-named one does. Loom documents get the skin's set as `LoomTheme.icons` (`LoomIconSet`): plain image names and system symbol names resolve there before the bundled image and the symbol, `symbol:` specs and theme images go through the host resolver, and the image cache is keyed by the set's identity. Menu glyphs show the skin's drawing instead of the Lottie frame.
- Sensitive screens, and protected and locked ones under a chain with an imported layer (`LoomSkinHost.keepsBuiltInLook`), keep the bundled drawings: `LoomSkinHost.apply` gives them `LoomSkinHost.bundledIcons`, a context with no icon set and a theme-image resolver over icons generated inside `TelegramVectorIcons.bundled { }`, a scope in which the skin is invisible.
- Each skin's set owns its rasters and its image cache. Switching skins replaces the set: the theme regenerates (the icon generation rises), documents rerender because `samePalette` compares the set, and the old set's caches go with it. Without icons nothing else changes: the bundled lookup reads the empty set under the lock it already takes (about 5 ns per lookup in Debug, within noise), a document's image resolves through one more nil check (opening 300 images measured the same as before), and the theme, its generation and the image cache keys stay as they were.
- The roles cascade down the chain like tokens. Built-in has no roles.

### Artwork for existing bitmap consumers

Use a contract for artwork that depends on data, such as a percentage or a stretchable mask. Add its document to `packages/TelegramTheme/Sources/ThemeInk/Loom`, declare `meta artwork = "ContractName"` and register the document ID in `ThemeInk`. Keep measurement and library calls in that document. The skin component receives the resulting values. The app and share extension bundle the same documents.

`LoomSkinHost.refresh` resolves implemented contracts and advances the artwork generation. Include that generation in long-lived bitmap cache keys. Pass already decoded frames through the local image slot so consecutive frames with the same name stay distinct. For a fitted attributed label use the element ID as the label slot and let the contract set its frame and ink.

Exercise the resolved document through `LoomContextInk` at 1× and 2×. A screen shot alone can miss an unsupported paint operation or a fallback to the bundled drawing. For an overlay already laid out by a screen, `artworkImage(source:scale:)` captures a named subtree inside a transparent wrapper. Keep opacity on the wrapper so the subtree itself draws.

## 9. The host

Swift hosts pass facts, never skin decisions:
- window facts: the window-buttons inset, whether the window draws a filled title bar, the window's width and height;
- measured geometry: a chrome's height comes from the document that draws it (an empty `TabBar` implementation measures 0 and the host lays out with 0);
- layout-time geometry: what a row needs before anything draws (the width of a bubble's status line decides where its text wraps) comes from a plan document the host evaluates off the main thread (`chat.history.status`, `chat.paid.presentation`). A skin can't replace a plan document, so it reads tokens: add the key to the document's defaults table, to `LoomSkin.ranges` and to skins.md, and the skin sets it in `style.tokens`. Don't shift an icon inside a skin SVG to fix its place; give the plan a token. The plan also chooses the look of what the host measures: text (`formatCompactNumber` counts, shortened signatures), a font role (`short`, `small`, `meta`), an ink (a palette key such as `grayTextBubble_incoming`, or `serviceText`, `white`) and theme icon keys for the read marks, the sending clock, the failed mark, the views eye and the dice stake (`statusLook` in `chat.history.status`, per surface: list, incoming, outgoing, media overlay, service overlay). The host only resolves those names (`ChatHistoryStatus.Look`), so a skin recolours them through the palette, redraws them through `icons` and resizes them through tokens;
- localized strings a contract may need (`cancel`), always, whether the built-in draws them or not;
- a page a skin presents as a box (`presentations.<id>.kind` `modal`) gets its footer from the page's own modal keys, `meta button` (runs `on primary`) and `meta cancelButton` (runs `on cancel`, else closes), and a header menu button from `meta boxMenu`, a state slot holding `["image", "label", "hidden"]` whose tap runs `on boxMenu` anchored at the button. The page draws nothing for them; `ModalChromeFooter` and `ModalChromeHeader` do.

The skin adapter translates the format 2 chat style into numeric metrics once. Chat layout uses the header height, panel insets and composer spacing. The split layout supplies the navigation tab height and the chat list reserves the measured title action width. Window effects respect both the chosen material and the user's Lite Mode settings.

A host sends facts, not colours, fonts or sizes. A `#rrggbb` string a library computes from the native palette never sees the skin's `style.day`/`style.night`; the document names theme keys and their derived forms instead (`accent@0.8` for an alpha, `accent.lighter`/`accent.darker` or `accent*1.15` for `NSColor.lighter()`/`darker()`, `card@0.4`), and measures text with `text.measure` rather than taking a size a host shaped with a fixed `NSFont`. The wallpaper-derived service colours are keys too: `emptyChatService` and `emptyChatServiceText` are `chatServiceItemColor` and `chatServiceItemTextColor`, and `blurServiceColor` is the literal `"#00000040|#00000080"` (the same bytes the host's hex had), so a pill, plate or chip on the wallpaper gets a `blur` fact rather than a colour (`MediaVisualPill`, `StickerDrawnStickerPill`, `RoundStampPill`, `RoundVideoPlayer`'s `pbl`, `ReactionChip`'s `ov`). When the colours belong to something other than the window's Loom theme (a chat's own theme in the composer), the host sends that palette once as raw data (`["text": …, "accent": …]`) and the document still picks the role per state (`chat.input.state.view`).

A host never reads `LoomSkinHost.chat?.panels`, `modalBox`, `chatListButtons`, `tabBarHidden` or the skin's id; `tools/lint-skin-branches` fails on it (section 11). `LoomSkinHost` keeps only what applies to every screen: the active skin's compiled prelude, its window style (title bar, menu, scrollbar, wallpaper, motion, presentations), its slots and its icon theme.

### Hosting child pages

Use `HostedPane(source: key)` for a child that owns its own Loom surface. It fills the proposed area. To limit its height, put the pane in a `VStack(spacing: 0)` and frame the stack. Use a keyed loop when the source can change so each child gets its own control. If another parent has taken the view, release the original binding with `releaseNativeControl(id:)` before retiring its slot.

For overlapping panes, `meta nativesFollowPaintOrder = true` on a Loom screen keeps native children in document order when pages mount later. Supply initial dimensions in the mock state and handle startup in `on appear()`. Use `meta appearanceAnimatedState = "animated"` to receive the transition flag before appearance handlers. Use `on hostResized()` after the host updates both dimensions and `on hostInsetsChanged()` after a `containerBottomState` update. Host writes do not invoke source `on change` handlers. Software shots leave native slots empty, so test slot frames in the parent and render each child separately.

## 10. Migrating a style switch

1. Find the `if` the switch adds in the core screen and the host.
2. Name the contract after what differs (the panel strip, the option list), give it the built-in branch as its default in its family's prelude module (`families/<family>.loom`), and list it in `contracts.json` with sample props.
3. Replace both branches in the core screen with one call. Move any side effect the branch held behind an event.
4. Put the skin branch into the official base skin's `components` (`skins/desktop-base`), and any colour into its theme.
5. Prove it: built-in shots pixel-identical, the skin's shots pixel-identical, the contract tests for every official skin, the screen's own tests in the skin matrix.
6. Delete the switch from the compiler, keeping a deprecated alias only while imported skins still use it: the alias turns on the official base skin's implementation of those contracts.

## 11. Gates

No skin change relies on someone looking at it. Each gate runs by itself:

| # | Gate | Runs | Fails when |
|---|---|---|---|
| 1 | Compile validation | In the app (XPC) on import, preview and launch; in `loom` for checked-in skins | A component breaks section 4 or its contract; it falls back and is listed in `failures` |
| 2 | Contract checks | The composer, for every implementation of every layer: signature, then the contract's sample compiled and checked | Events, ids or roles differ from the contract, or the root stops being one view |
| 3 | Skin×screen matrix | The `.test.loom` of every core screen that calls a contract, once per skin, with the protected prelude for protected screens | A core screen's behaviour changes under a skin (the «1 instead of typing» class) |
| 4 | Golden snapshots | `loom shot --all` of every core screen that calls a contract and has a mock, per skin and for the built-in look, day and night; SHA-256 per shot in `skins/goldens/<skin>.json`, compared on the macOS major they were recorded on | A shot changes without `--update` |
| 5 | `tools/skins/verify [<skin>…]` | Runs 1–4 for each skin folder and `builtin` (all of them without arguments); `--out` keeps the shots; `--changed <path>…` limits 3–4 to the core screens those files reach | Any gate fails |

- Gate 4 shots, like `loom shot` with `LOOM_SKIN_SOURCE`, show the skin's components and tokens in the built-in Loom colours: `style.day`/`style.night` and `style.palette` apply only in the app, so a theme key that only the skin defines resolves to nothing there. Check colours in the app.
- Goldens drift whenever other screens change on `beta`, so record only the shots your change moves: `tools/skins/verify --changed <files> --update` rewrites only the screens your files reach; otherwise compare `--out` with a render of the base commit and copy just those hashes into `skins/goldens/<skin>.json`; a plain `--update` would also record everyone else's drift. A skin that already fails gate 1 at the base gets no gates 3–4 from `verify`; render its shots the same way verify does (`loomc-telegram export-profile` with `LOOM_SKIN_SOURCE`, then `loomc-telegram shot <doc> --repo <root> --profile <profile> --all <dir>`) at the base and with your change.
- Every landing runs the gates: `tools/tgprecommit --base origin/beta` runs `tools/skins/verify` in full when a change touches `skins/`, `tools/skins/`, LoomTelegram, the Loom CLI or engine, LoomCompilerXPC, the modal chrome or `alerts.modal` (about 2 minutes), and `tools/skins/verify --changed <files>` when it edits Loom documents or mocks (seconds: only the core screens those files reach, a module through every screen importing it). Run the same by hand with `tools/skins/verify --changed $(git diff --name-only origin/beta...)`; a path that is not a Loom document, mock or test checks every screen. CI's `skins` job runs the full gates.
- Shots are reproducible on any Mac with the goldens' macOS major: `verify` fixes the document locale (`en_US`), the time zone (UTC) and the system clock's locale (`LOOM_CLOCK_LOCALE=en_AU`, which the goldens were recorded with), so a machine's own 12- or 24-hour setting doesn't move `format.time` shots.
- `buildbox/loom-publish.py sign-skins` refuses to sign an official package that has no goldens or isn't packed from its folder.
- `loom shot` with a skin profile proves layout, not colour: the CLI theme has neither the skin's `style.day`/`style.night` nor Telegram's chat list keys (`listSelection`, `chatBadge`, `onlineDot`, …), so those fills fall back. Host-set state such as the chat list's `tokens` record comes only from the mock. Check colours in the app.
- The Loom CLI carries the prelude, the families and `contracts.json` in the resource bundle it was built with. After editing them, run it through `tools/loom/loom`, which rebuilds when a source is newer; a saved `LOOM_BIN` path keeps rendering and testing the old prelude.
- `tools/lint-skin-branches` (tgprecommit and CI's `package-deps` job) fails on a new skin branch in a core document (`skin.panels`, `composerPanels`, `meta boxState`, a skinned row height) or in Swift (`LoomSkinHost.chatListButtons`, `tabBarHidden`, `classicChrome`, `deprecatedBox`, `chrome(screen:)`). Its baseline is in `tools/lint-skin-branches.baseline.json` and only shrinks.
- Next step: per-contract behaviour harnesses (`skins/contracts/<Contract>.test.loom`) for contracts that no core screen with a test calls yet.
- A core screen's `.test.loom` runs under every skin, so it asserts behaviour and relations (centred, stacked, inside the column, on whole device pixels), not one skin's coordinates; the goldens pin each skin's pixels.
- `loom shot` with `LOOM_SKIN_SOURCE` (and the goldens) applies a skin's components only, not its `style`: colours come from the exported app theme in `tools/loom/theme/themes.json`, which lacks the skin role keys, so an implementation that uses one (`serviceBackground`, `sectionBar`) draws nothing there, and tokens never reach a mock. To see a skin's colours, shoot through a scratch `--repo` whose `tools/loom/theme/themes.json` has the skin's `style.day` and `style.night` (in a skin folder, the `day` and `night` values of `palette.json`'s `loom` keys, plus the derived role keys from `LoomSkinThemeKeys`) merged into `Day` and `Night`, with the other folders linked to the checkout. The CLI reads `theme/themes.json` in its overrides folder (`~/Library/Application Support/Telegram Loom Screens`, where a Debug app exports its theme) before the `--repo` one, so run the shot with `HOME` pointing at a scratch folder, or the repo's colours are ignored.

## 12. Delivery over the air

Skins ship like `.loom` screen updates (`docs/SHIPPING_BETA.md`, "Screen fixes without an app build"; [downloaded updates](../screens/files-and-overrides.md#downloaded-updates)):
- Next step: a `publish` command next to `tools/skins/verify` runs `verify`, packs the folder, signs the bytes with the channel key and writes `skin-<platform>-<id>-<version>.tgskin` with its `.sig` and an index entry: `{id, platform, version, contracts, extends, minimumBuild, maximumBuild, minimumLoom, maximumLoom, sha256}`.
- The app takes an entry only for its platform, its build and Loom ranges, a version newer than the installed one, and contract versions it implements; it verifies the signature, compiles in XPC, and keeps the previous package until the new one compiles. A newer package whose components fail keeps those components on their fallback; the rest applies.
- Next step: carry the index in the signed `loom-index-<flavour>.json` and download it with the Loom updater (`LoomUpdates`), into `Application Support/Telegram Skins/<flavour>/`. Today official skins come only from the bundle.

## 13. Budgets

- Skin resolution happens at compile time; rendering a skinned screen costs what the built-in costs.
- Switching skins compiles every eligible screen once, off the main thread; launching with a skin reuses the cache.
- The compiled skin (prelude, style, theme, screens) is bounded by the package limits; the worker keeps at most 4 decoded documents in memory.
- Measured in Release, alternating base and new pairs: skin apply, launch with a skin, chat open, chat list scroll and modal open. A skin change that slows any of them is a bug.

## 14. Adding a platform skin

1. Create `skins/<id>/manifest.json` with `id`, `platform`, `version`, and `extends` (usually `desktop-base` for a desktop platform, nothing for a theme-only skin).
2. Set tokens, palette and icon roles. Run `tools/skins/verify <id>`: it already passes, because every contract falls back to the parent.
3. Override the contracts whose design differs, one at a time, each in `components/<Contract>.loom`; the packer records its version. `tools/skins/verify <id>` runs the contract tests and the matrix for each.
4. Record goldens with `tools/skins/verify <id> --update` and read the shots.
5. Commit the folder only; the build packs it into the app. CI runs the gates for every folder in `skins/`.

Preview a screen with the skin folder, without packing: `LOOM_SKIN_SOURCE=$PWD/skins/<id> tools/loom/loom shot <screen> --repo . --all <dir>` (the same variable works for `loom test`). The CLI counts every folder in the chain as official, so a protected screen (section 7) gets the skin's whole prelude, as in the app; `LOOM_SKIN_PROTECTED=1` selects the protected prelude explicitly. Under an imported copy the app keeps the built-in lists in `settings.privacy` and `settings.appupdate`. Host-shaped values such as `titleSpans` are missing from mocks, so add them to a scratch copy of the mock when a component draws them.

CLI shots and `verify` draw the Loom palette and the compiled SVGs exported with an ordinary skin profile. A component can show `icons/example.svg` with `Image("example")`. Check both palettes on a fixture that actually enters the branch. The protected profile omits the icon table. A dot in a shot can be a placeholder for missing hosted media or a native theme asset.

Check the native palette, menus and wallpaper in the app. For headless comparisons, use a package snapshot with the compiled skin prelude, the selected palette and the skin’s resolved style. Capture the same day and night fixtures before and after the change.

The app compiles skinned screens at user trust, so a document that calls a `sensitive` library function shows unskinned under any skin, official ones too. Put sensitive actions in a separate bundled document with `meta sensitive = true`, with its own library bindings. Host the protected content in an `EmbeddedScreenSlot`. Keep the parent free of account actions and never take the action target from the slot.

If `tgdev windows` shows only a 1×1 window with ID −1, check for a logged-in macOS GUI session before debugging a missing modal. For offscreen layout checks, `tools/loom/loom tree <file> --repo .` prints the resolved frames. Supply the host window dimensions and placement in a scratch mock. Record the rendering method alongside the images because the CLI leaves native content slots empty.

Set `SCREENLAB_SKIN_CACHE` to an empty scratch directory for a cold check. The warm-up counts standalone attempts on imported modules with no root view and refusals for sensitive actions as failures. Later runs count cached refusals as hits. Check the requested screen's log and the `id` and `failure` fields in the cached `.loomc` header before concluding that an override ran. Lab-only documents outside the screen catalog may use their bundled presentation.

To recheck a goldens update on another machine, compare a base run with a branch run on the same machine and take only the hashes that differ between them; the other differences are machine drift. To tell what moved a stale golden, put the screen's document and mock from before a suspect commit back in the checkout and shoot them with today's CLI (`loomc-telegram shot <doc> --repo <root> --all <dir>` in verify's environment): when that reproduces the golden hash, that commit explains the whole diff, and a pixel diff against the new shot shows what it changed. A branch that ran a plain `--update` on an old base records its stale shots over newer ones, so check a golden's history before trusting it as the before.

## 15. Agents and live editing

A paired agent works on drafts through the `loom_skin_*` MCP tools of a Debug or direct-download build with Allow AI Tools on ([loom-dev-mcp.md](../tools/loom-dev-mcp.md#skins)). `TelegramSkins.perform` (SettingsUI) runs them on the import path, so a draft gets exactly the checks and fallbacks of an imported file:
- A draft is a format 2 package in the pairing's private folder. `loom_skin_create` starts it empty or with `extends` set to an official skin (`desktop-base`, `tdesktop`). `loom_skin_override` writes a component and records its contract version in `manifest.contracts`; `loom_skin_set_tokens` merges `style` and `theme`. LoomCompilerXPC makes the edits (`editSkin`); the app never parses the package.
- Every edit compiles the whole chain in LoomCompilerXPC (`compileSkin`) with the draft as an imported layer: the probe runs, protected contracts are refused, locked and sensitive screens stay out of reach. The reply's `problems` give each failure with its line, column and source line in the draft.
- `loom_skin_preview` activates the compiled package without touching the saved choice. While a draft is the preview, each valid edit activates the new package at once (`live: true`): the user prelude worker recompiles the affected screens in the background and open screens reload in place. An invalid edit keeps the last good preview.
- The message history (`chat.history.list`, `chat.history.list.drawn`) resolves through the same resolver when a chat opens, in release builds too, so contracts such as `BubbleFrame` reach real messages. A chat that is already open keeps its document until it opens again; palette changes reach it at once.
- `loom_skin_reset`, and deleting the previewed draft, return to the user's saved choice; ⌘⌥⇧R and `-ResetSkin` still restore Built-in.
- An agent never signs. A draft is never official, even when it extends one, and its export is an ordinary imported package.

## 16. Status

Built (December 2026): contracts with compile-time resolution down the `extends` chain, format 2 manifests (platform, semver, parent, contract versions), per-component fallback, official-only protected contracts and the protected prelude, icon colour roles, gates 1–5, the lint, and the publish refusal. The modal box is migrated: `ModalChromeHeader`, `ModalChromeFooter`, `AlertMessage`, `AlertOptions` and `AlertActions` replace the `style.modal` switch, which the compiler still accepts and the app ignores. `skins/desktop-base` carries the desktop implementations, and `tdesktop` extends it.

The skin branch baseline is empty. `ModerationPage` selects the grouped or checklist presentation inside the protected prelude. `HeaderPanelStrip`, `ComposerPanelStrip` and `ChatListRowContent` own the panel and row variants. The core supplies their content, actions and geometry.

Agent tools (December 2026): drafts from a template, contract lookup with the implementing layer, located problems, live re-apply of the previewed draft, reset to the user's choice and draft deletion.

Icon drawings (December 2026): `icons` in the package, compiled in LoomCompilerXPC, resolved before the bundled icons everywhere but protected, locked and sensitive screens; `tdesktop` replaces the search, compose, attach and settings icons and the drawer's gear.

Protected screens (December 2026): locked screens take an official chain's `protected` components like protected screens, so the tdesktop toast, alerts and privacy screens draw tdesktop's implementations; the toast timing is a validated `toast` window key that the toast document reads as state; an imported layer may implement 176 components.

Screen chrome (December 2026): the surface under every pushed page's navigation bar is the protected `NavigationBarSurface` contract (`navigation.bar.loom` in LoomNative, resolved like `modal.chrome` and built only while the chain implements it), and `style.presentations` takes any screen id: the screen registry presents any pushed Loom screen the skin names as a box, the `*` entry turns every other Loom push into the main column into a box (`LoomSkinHost.routePush`, installed as the main `MajorNavigationController`'s `pushInterceptor`; a push while a skin box is shown goes into that box, while chats, native pages, `default` entries and `meta column = true` documents stay in the column and close the boxes). The modal chrome document computes the box from the record (`width`, `height`, `margin`, `verticalMargin`), and `tools/skins/verify` refuses ids that name no screen. The back, title and action buttons are the protected `NavigationBarContent` contract in the same document. Every controller, legacy or Loom, describes its bar as raw data (`ViewController.navigationBarActions`, `navigationBackKind`, the standard bar views), and the document's `navigationBack` and `navigationAction(id)` events reach the controller (`executeReturn`, `performNavigationBarAction`, which fires the native button's own handler, so anchored menus keep working). A side the page draws itself (tabs, a custom title, a legacy stacked bar) arrives as nil and stays native. The built-in implementation draws the macOS bar itself (glass pills with the engine's `.glass`, the title centred over the bar; `NavigationBarContentTests` holds it to the old native frames), so the host always removes the native parts the bar holds and passes clicks on them to the document; a page gets its surface only once it has a bar, and a `sensitive` page gets the bundled document. A profile page's top bar is `ProfileNavigationSurface` (tdesktop: a flat bar on the header colour, the native fade on coloured pages). Profile cards take their side margin from the skin's `pageInset` and their widest size from `profileCardWidth` (`LoomSkinHost.token`, density-scaled like the prelude). The legacy profile rows (`TextAndLabelItem` and the other `PeerInfoRowItem`s) still measure their rich text in Swift at that width: their values carry entities, custom emoji, code blocks and the More fold, which `text.measure` and `Text(spans:)` can only replace once each row is a Loom row.

Server delivery and the publish command remain separate work.
