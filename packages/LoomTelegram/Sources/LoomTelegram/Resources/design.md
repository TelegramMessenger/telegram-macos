# Telegram UI guidelines

How Telegram screens look and which prelude components and values make that look. The tables are measured from the prelude, the theme and the app's 631 screens by `tools/loom/design-guide.py`; every snippet compiles with the Telegram prelude (a test checks it). One section: `loom docs design <heading>`, for example `loom docs design snippets`. Prelude sources: `loom docs prelude`; the people-facing guide is `docs/loom/design/README.md`.

## Rules

1. **Build from the prelude.** A page is `Screen { }` (scrolls, grouped `.background`). A section is `SectionGap()`, `Header(text:)`, `Card { rows }`, `Footer(text:)`. Don't draw your own card, row, header or button chrome when a component exists.
2. **Theme tokens only** for chrome: `.text`, `.secondary`, `.accent`, `.card`, `.background`, `.listGray`, `.separator`, `.red`. They follow the user's theme and dark mode. Hex only for content art.
3. **Type:** `.font(.row)` (14) for row titles, `.font(.body)` (13) for descriptions, `.font(.caption)` (11.5, `.listGray`) for section headers and footers. Explicit sizes stay between 11 and 15; titles are `weight: .medium`, never bold 19+. Heroes may go to 20 or 22.
4. **Geometry:** the page inset is 20 (`Card` adds it), rows pad 14 inside and are 40 high (peer rows 50 with a 36 avatar), sections are 20 apart, header and footer text starts at 34. Cards have radius 20; tiles 10 to 18 with `curve: "continuous"`; buttons are capsules (`.glass(radius: 999)`); chrome buttons are 36 pt circles.
5. **Rows:** `Row(id:) { RowIcon(name:); RowTitle(text:); Spacer(); RowValue(text:); RowNext() }`. `Row` highlights on press and emits `open(id)`; `SwitchRow` emits `toggle(id)`; `ActionRow` is an accent link row. Separate rows with `RowSeparator()`, `inset: 34` after a `RowIcon`, `46` between `PeerRow`s. A destructive action is `ActionRow(color: "red")` in its own card at the end.
6. **Modals get their header from the host:** `meta presentation = "modal"`, `title "Key"`, `meta closeButton = true`, `meta button = "Key"` with `on primary()`, `meta width` 340 to 400. The content is a `Screen { }`. No Cancel button and no second title in the content. Draw a header yourself only in a custom layout, with `ModalHeader`.
7. **Empty, loading and error states** sit centered on the page background without a card: an icon or the duck (100 to 120), a title at 15 medium, text at 13 `.secondary`. Give them a fixed or minimum height so switching states doesn't resize the view. Loading is `LoadingState()` or a `Spinner()`.
8. **Lists:** a short list in a card is `for x in slice(xs, 0, 50) key x.id { … }`; data that can be long is `ScrollView { List(spacing: 0) { for x in xs key x.id { … } } }.grow()`. Always key the loop.
9. **Every state change animates.** A view: `.animation(duration: 0.2, curve: "easeOut")`. A view that appears or disappears: `.transition(.fade)`. List rows: `.transition("fade")` and the change inside `withAnimation(0.2)` (app hosts also animate structure for 0.2 s unless `meta structuralAnimation = 0`). Text that changes: `.contentTransition("textMorph")`. Buttons and chrome: `.pressScale(1.03)`; rows already have `pressColor(.highlight)`.
10. **Glass is for floating chrome only:** close and back buttons and the bottom pill. Content is never glass.
11. **Padding is inside** a view's background, glass and frame, whatever the order. Space outside is `.margin(…)`: `.margin(h: 20)` insets a custom card, list or pill from the page edge.
12. Every user-visible string is `l10n("Key")` (snippets use plain text for brevity). Everything a test or the user taps has an `.id`.
13. Check light and dark: `loom shot <screen> --dark out.png`, or `loom_render` with theme `Night`.

## Snippets

### Settings page in cards

```loom
state notify = true
state sound = "Note"
on toggle(id) { if id == "notify" { notify = !notify } }
on open(id) { sound = id == "sound" ? "Chime" : sound }
Screen {
    SectionGap()
    Header(text: "Notifications")
    Card {
        SwitchRow(title: "Show notifications", on: notify, id: "notify")
        RowSeparator()
        Row(id: "sound") { RowTitle(text: "Sound"); Spacer(); RowValue(text: sound).contentTransition("textMorph"); RowNext() }
    }
    Footer(text: "Applies to new messages.")
    SectionGap()
    Card {
        Row(id: "privacy") { RowIcon(name: "icon.settingsPrivacy"); RowTitle(text: "Privacy"); Spacer(); RowNext() }
        RowSeparator(inset: 34)
        Row(id: "data") { RowIcon(name: "icon.settingsStorage"); RowTitle(text: "Data and Storage"); Spacer(); RowNext() }
    }
    SectionGap()
    Card { ActionRow(title: "Reset", id: "reset", color: "red") }
}
```

### Modal with the host header

```loom
title "Example.Title"
meta presentation = "modal"
meta closeButton = true
meta button = "Example.Save"
meta returnKey = "primary"
meta width = 360
import ui
state name = ""
on primary() { if trim(name) == "" { ui.shake("name") } }
Screen {
    SectionGap()
    Header(text: "Name")
    Card { InputRow(text: $name, id: "name", placeholder: "Agent name", limit: 60) }
    Footer(text: "Shown in the chat header.")
}
```

### Panel with its own header

```loom
state items = [["id": "a", "title": "First"], ["id": "b", "title": "Second"]]
ZStack(alignment: .topLeading) {
    VStack(spacing: 0, alignment: .leading) {
        Spacer().frame(height: 56)
        ScrollView {
            VStack(spacing: 0) {
                Card {
                    for it, i in slice(items, 0, 20) key it.id {
                        VStack(spacing: 0) { if i > 0 { RowSeparator() }; LinkRow(title: it.title, id: it.id) }.transition("fade")
                    }
                }
                Spacer().frame(height: 20)
            }
        }.grow()
    }.fillWidth().fillHeight()
    ModalHeader(title: "Panel", closeImage: "icon.glassClose")
}.fillWidth().fillHeight().background(.background)
```

### Row with avatar, title and trailing value

```loom
state people = [["id": "peer:1", "name": "Anna", "status": "online", "count": "3"], ["id": "peer:2", "name": "Mom", "status": "last seen recently", "count": ""]]
on open(id) { withAnimation(0.2) { people = filter(people, p => p.id != id) } }
Screen {
    SectionGap()
    Header(text: "Contacts")
    Card {
        for p, i in slice(people, 0, 50) key p.id {
            VStack(spacing: 0) {
                if i > 0 { RowSeparator(inset: 46) }
                PeerRow(id: p.id, avatar: p.id, title: p.name, status: p.status, statusColor: p.status == "online" ? "accent" : "secondary", value: p.count)
            }.transition("fade")
        }
    }
}
```

### Empty state

```loom
state query = ""
VStack(spacing: 0, alignment: .center) {
    Spacer()
    Media("lottie:duck_empty:once").frame(width: 120, height: 120)
    Text("No results").font(size: 15, weight: .medium).color(.text).textAlign(.center).padding(top: 16).fillWidth()
    Text("Try another word.").font(.body).color(.secondary).textAlign(.center).padding(top: 6).frame(maxWidth: 340)
    Spacer()
}.padding(h: 40).frame(minHeight: 260).fillWidth().fillHeight().background(.background).transition(.fade)
```

### Scrolling list with search, insert and remove

```loom
state query = ""
state items = [["id": 1, "title": "Design"], ["id": 2, "title": "Backend"]]
state next = 3
on open(id) { withAnimation(0.2) { items = filter(items, x => "\(x.id)" != id) } }
VStack(spacing: 0) {
    SearchField("Search", text: $query).padding(h: 20, v: 10)
    ScrollView {
        List(spacing: 0) {
            for it, i in filter(items, x => query == "" || contains(lower(x.title), lower(query))) key it.id {
                VStack(spacing: 0) {
                    if i > 0 { RowSeparator() }
                    Row(id: "\(it.id)") { RowTitle(text: it.title); Spacer(); RowNext() }
                }.transition("fade")
            }
        }.background(.card).cornerRadius(20).clip().margin(h: 20)
    }.grow()
    ModalWideButton(title: "Add", color: "accentText").glass(radius: 999, tint: .accent, interactive: true).margin(h: 20, top: 8, bottom: 20)
        .onTap { withAnimation(0.2) { items = [["id": next, "title": "Item \(next)"]] + items; next += 1 } }.id("add")
}.fillWidth().fillHeight().background(.background)
```

### Motion defaults

```loom
state open = false
state count = 0
VStack(spacing: 10, alignment: .leading) {
    Card {
        Row(id: "toggle") { RowTitle(text: "Details"); Spacer(); Image("next").rotation(open ? 90 : 0).animation(duration: 0.2, curve: "easeOut") }
            .onTap { withAnimation(0.2) { open = !open } }
        if open { Text("Shown with a fade.").font(.body).color(.secondary).padding(h: 14, v: 10).transition(.fade) }
    }.clip().animation(duration: 0.2, curve: "easeOut")
    Text("\(count)").font(size: 22, weight: .medium).contentTransition("textMorph").padding(h: 34)
    ImageButton(image: "icon.glassClose", width: 36, height: 36, scale: 1.03).glass(radius: 18).margin(leading: 20).onTap { count += 1 }.id("bump")
}.padding(v: 20).fillWidth().background(.background)
```

## Screen structure

| What | Most used (×screens) |
|---|---|
| top-level view | `Screen` ×150, `ZStack` ×111, `ScrollView` ×60, `FillScreen` ×59, `SettingsScreen` ×46, `VStack` ×45, `Text` ×12, `HStack` ×8 |
| `meta` | `presentation = "modal"` ×235, `background = "clear"` ×198, `acceptsFocus = false` ×167, `closeButton = true` ×145, `structuralAnimation = 0` ×118, `returnKey = "primary"` ×116, `priority = "medium"` ×73, `height = 300` ×56, `widthState = "width"` ×56, `buttonState = "button"` ×47 |

## Components

The prelude components the screens use most (parameters with defaults; `{ … }` takes content). Full sources: `loom docs prelude`.

| Component | Screens using it |
|---|---|
| `SectionGap()` | 268 |
| `Card(trailing = 1) { … }` | 226 |
| `RowSeparator(inset = 0)` | 159 |
| `Header(text, selectable = false, tight = false)` | 153 |
| `Screen() { … }` | 152 |
| `Footer(text, selectable = false, bold = true, tight = false)` | 135 |
| `Row(id, height = 40, enabled = true) { … }` | 125 |
| `RowTitle(text, color = "text", enabled = true)` | 111 |
| `ImageButton(image, width = 0, height = 0, background = "", hover = "", …)` | 92 |
| `FillScreen(bottom = 20) { … }` | 64 |
| `TextButton(title, size = 13, weight = "regular", color = "accent", background = "", …)` | 63 |
| `SwitchRow(title, on, id, enabled = true, controlled = false)` | 62 |
| `InputRow(text, id, placeholder = "", limit = 0, secure = false, …)` | 56 |
| `PeerRow(id, avatar, title, status = "", statusColor = "secondary", …)` | 50 |
| `RowNext(gap = 6)` | 49 |
| `SettingsScreen() { … }` | 49 |
| `ActionRow(title, id, color = "accent")` | 43 |
| `RowIcon(name)` | 29 |
| `Checkbox(selected, selectedImage = "icon.chatToggleSelected", unselectedImage = "icon.chatToggleUnselected", role = "checkBox")` | 26 |
| `RowValue(text)` | 26 |
| `LinkRow(title, id, value = "")` | 21 |
| `LoadingRow(height = 42)` | 21 |
| `RowCheck(on)` | 21 |
| `RowSwitch(on, enabled = true, controlled = false)` | 20 |

## Colors

| Token | Day | Night | Screens | Uses |
|---|---|---|---|---|
| `.text` | #000000 | #ffffff | 214 | 464 |
| `.secondary` | #999999 | #b1c3d5 | 193 | 421 |
| `.card` | #ffffff | #18222d | 122 | 178 |
| `.accent` | #2481cc | #2ea6ff | 110 | 184 |
| `.listGray` | #6d6d71 | #b1c3d5 | 77 | 135 |
| `.background` | #efeff3 | #101820 | 58 | 70 |
| `.accentText` | #ffffff | #ffffff | 53 | 70 |
| `.white` | #ffffff | #ffffff | 48 | 120 |
| `.surface` | #f4f4f4 | #213040 | 47 | 70 |
| `.separator` | #eaeaea | #213040 | 40 | 93 |
| `.red` | #ff3b30 | #ef5b5b | 34 | 50 |
| `.highlight` | #f8f8f8 | #161f29 | 30 | 50 |
| `.track` | #e4e4e4 | #213040 | 15 | 15 |
| `.black` | #000000 | #000000 | 11 | 13 |
| `.grayIcon` | #9e9e9e | #b1c3d5 | 9 | 12 |
| `.accentIcon` | — | — | 6 | 7 |
| `.green` | #63da6e | #49ad51 | 5 | 6 |

As `.background`: .card ×165, .accent ×85, .surface ×67, .background ×58, .separator ×33, .track ×14.
As `.color`: .text ×459, .secondary ×410, .listGray ×135, .white ×106, .accent ×78, .accentText ×69.

## Fonts

| Style | Size, weight | Uses |
|---|---|---|
| `.body` | 13 regular | 315 |
| `.caption` | 11.5 regular | 92 |
| `.row` | 14 regular | 81 |
| `.headline` | 13 medium | 9 |
| `.title` | 15 medium | 9 |
| `.callout` | 12 regular | 8 |
| `.footnote` | 11 regular | 6 |
| `.title2` | 14 medium | 4 |
| `.subheadline` | 12 regular | 1 |
| `.largeTitle` | 18 semibold | 0 |

Explicit `font(size:weight:)`: 13 regular ×282, 13 medium ×203, 12 regular ×119, 14 medium ×118, 11 regular ×69, 14 regular ×56, 15 medium ×55, 11 medium ×32.

## Spacing, radii and sizes

| Property | Most used values (×uses) |
|---|---|
| `.cornerRadius(n)` | 10 ×129, 20 ×91, 15 ×45, 5 ×40, 18 ×32, 12 ×29, 14 ×28, 8 ×26 |
| corner `curve:` | continuous ×260, drawn ×18, path ×4 |
| `.glass(radius:)` | 999 ×79, 20 ×62, 18 ×44, 15 ×12, 0 ×7 |
| `.glass(tint:)` | .accent ×30, .card ×7, .backdropTint ×1, .background ×1 |
| `.glass(appearance:)` | dark ×48, light ×21, chrome ×3 |
| `.padding(n)` | 10 ×15, 12 ×7, 20 ×5, 8 ×5, 5 ×3 |
| `.padding(h:)` | 20 ×236, 10 ×117, 14 ×108, 30 ×33, 5 ×28, 2 ×24, 16 ×20, 4 ×18 |
| `.padding(v:)` | 12 ×50, 10 ×28, 3 ×28, 2 ×20, 4 ×20, 5 ×19 |
| `.padding(top:)` | 10 ×106, 12 ×72, 2 ×72, 4 ×60, 20 ×42, 5 ×42 |
| `.padding(bottom:)` | 2 ×73, 1 ×67, 5 ×44, 10 ×43, 20 ×40, 12 ×33 |
| `.padding(leading:)` | 10 ×106, 20 ×83, 14 ×76, 34 ×62, 16 ×44, 5 ×19 |
| `.margin(h:)` | 20 ×28, 10 ×10, 12 ×5, 30 ×3, 1 ×1 |
| `.margin(top:)` | 10 ×63, 5 ×47, 3 ×32, 4 ×28, 2 ×27 |
| `.margin(leading:)` | 10 ×76, 5 ×32, 14 ×25, 20 ×23, 16 ×22 |
| `VStack(spacing:)` | 0 ×725, 2 ×40, 10 ×39, 4 ×34, 3 ×27, 8 ×22, 6 ×20, 1 ×16 |
| `HStack(spacing:)` | 0 ×638, 10 ×118, 4 ×42, 6 ×39, 8 ×37, 5 ×31, 2 ×24, 12 ×22 |
| `Row(height:)` | 40 ×209, 48 ×20, 41 ×9, 50 ×8, 0 ×4, 49 ×3 |
| `RowSeparator(inset:)` | 0 ×320, 34 ×35, 46 ×24, 40 ×15, 50 ×14, 38 ×13 |
| `PeerRow(height:, photo:)` | 50 ×27, 42 ×8, 44 ×7, 46 ×7; photo 36 ×31, 30 ×12, 32 ×12, 50 ×2 |
| `.frame(height:)` | 40 ×339, 30 ×285, 10 ×215, 20 ×195, 50 ×181, 16 ×114, 36 ×113, 24 ×97 |
| square `.frame(width: n, height: n)` | 30 ×134, 40 ×88, 20 ×75, 36 ×66, 24 ×64, 80 ×46, 50 ×42, 60 ×38 |
| modal `meta width` | 340 ×45, 360 ×30, 380 ×26, 300 ×21, 350 ×13, 400 ×10 |
| modal `meta height` | 300 ×56, 400 ×10, 500 ×7, 0 ×6, 350 ×6, 360 ×5 |

## Motion

| Motion | Most used (×uses) |
|---|---|
| `.animation(…)` | animation(duration: 0.2, curve: "easeOut") ×124, animation(duration: 0.2, curve: "easeInOut") ×40, animation(0.2) ×10, animation(duration: 0.2, curve: "linear") ×10, animation(duration: 0.25, curve: "easeOut") ×8, animation(duration: 0.4, curve: "easeInOut") ×8 |
| `withAnimation(s)` | 0.2 ×5, 0.06 ×2, 0.3 ×1, 0.4 ×1 |
| `.transition(…)` | "fade" ×54, "bounce" ×21, "none" ×19, "fade\|fade" ×13, "\|fade" ×6, "grow\|shrink" ×5, "none\|fade" ×4, "springGrow@0.1/0.2\|shrink@0.01/0.2" ×4 |
| `.contentTransition(…)` | "textMorph" ×28, "fade" ×4, "numeric" ×2 |
| `.pressScale(n)` | 1.03 ×261, 0.95 ×18, 0.85 ×4, 0.97 ×4 |
| `.pressOpacity(n)` | 1 ×318, 0.8 ×7, 0.7 ×2, 0.6 ×1 |
| `.pressColor(…)` | .highlight ×45, .accent ×4, .cardLighter ×3 |
| `meta structuralAnimation` | 0 ×118, 0.2 ×9, 0.3 ×1 |
