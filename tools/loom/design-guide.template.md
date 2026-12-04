# Telegram UI guidelines

How Telegram screens look and which prelude components and values make that look. The tables are measured from the prelude, the theme and the app's {{summary}} by `tools/loom/design-guide.py`; every snippet compiles with the Telegram prelude (a test checks it). One section: `loom docs design <heading>`, for example `loom docs design snippets`. Prelude sources: `loom docs prelude`; the people-facing guide is `docs/loom/design/README.md`.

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

{{structure}}

## Components

The prelude components the screens use most (parameters with defaults; `{ … }` takes content). Full sources: `loom docs prelude`.

{{components}}

## Colors

{{colors}}

## Fonts

{{fonts}}

## Spacing, radii and sizes

{{values}}

## Motion

{{motion}}
