# Telegram UI guidelines

How Telegram screens look and which prelude components and values make that look. The tables are measured from the prelude, the theme and the app's {{summary}} by `tools/loom/design-guide.py`; every snippet compiles with the Telegram prelude (a test checks it). One section: `loom docs design <heading>`, for example `loom docs design snippets`. Prelude sources: `loom docs prelude`; the people-facing guide is `docs/loom/design/README.md`.

**Before any UI work, read the "Guidelines: good and bad UI" section of this guide** (`loom docs design` and its next parts; in the repository it is `docs/loom/design/guidelines.md`). It says what good and bad UI look like in this app (layout, motion, glass), lists the anti-patterns agents keep shipping with their fixes, and ends with the self-review checklist to run on day and night shots before showing UI to a person. `docs/loom/design/snippets.md` has 16 more compiled recipes (glass badge with a rolling counter, floating glass controls, text-colour header, pane switch, skeleton hand-over, Reduce Motion, loading in a button, waiting in a row, a switch or a menu's row).

## Rules

1. **Build from the prelude.** A page is `Screen { }` (scrolls, grouped `.background`). A section is `SectionGap()`, `Header(text:)`, `Card { rows }`, `Footer(text:)`. Don't draw your own card, row, header or button chrome when a component exists. A settings page or form of standard rows is a description: `SettingsPage(sections: [ … ])` or `FormPage` builds the same views (`loom docs prelude/page-kits`). So is an info or confirm sheet (`InfoSheet(blocks: [ … ])`, `loom docs prelude/info-sheets`) and a searchable list (`ListPage(items:query:)`, `loom docs prelude/list-pages`).
2. **Theme tokens only** for chrome: `.text`, `.secondary`, `.accent`, `.card`, `.background`, `.listGray`, `.separator`, `.red`. They follow the user's theme and dark mode. Hex only for content art.
3. **Type:** `.font(.row)` (14) for row titles, `.font(.body)` (13) for descriptions, `.font(.caption)` (11.5, `.listGray`) for section headers and footers. Explicit sizes stay between 11 and 15; titles are `weight: .medium`, never bold 19+. Heroes may go to 20 or 22.
4. **Geometry:** the page inset is 20 (`Card` adds it), rows pad 14 inside and are 40 high (peer rows 50 with a 36 avatar), sections are 20 apart, header and footer text starts at 34. Cards have radius 20; tiles 10 to 18 with `curve: "continuous"`; buttons are capsules (`.glass(radius: 999)`); chrome buttons are 36 pt circles.
5. **Rows:** `Row(id:) { RowIcon(name:); RowTitle(text:); Spacer(); RowValue(text:); RowNext() }`. `Row` highlights on press and emits `open(id)`; `SwitchRow` emits `toggle(id)`; `ActionRow` is an accent link row. Separate rows with `RowSeparator()`, `inset: 34` after a `RowIcon`, `46` between `PeerRow`s. A destructive action is `ActionRow(color: "red")` in its own card at the end.
6. **Modals get their header from the host:** `meta presentation = "modal"`, `title "Key"`, `meta closeButton = true`, `meta button = "Key"` with `on primary()`, `meta width` 340 to 400. The content is a `Screen { }`. No Cancel button and no second title in the content. Draw a header yourself only in a custom layout, with `ModalHeader`.
7. **Empty, loading and error states** sit centered on the page background without a card: an icon or the duck (100 to 120), a title at 15 medium, text at 13 `.secondary`. Give them a fixed or minimum height so switching states doesn't resize the view. Loading is `LoadingState()` or a `Spinner()`.
8. **Lists:** a short list in a card is `for x in slice(xs, 0, 50) key x.id { … }`; data that can be long is `ScrollView { List(spacing: 0) { for x in xs key x.id { … } } }.grow()`. Always key the loop.
9. **Every state change animates, quickly.** Feedback takes 0.2 to 0.35 s, ease out. A view: `.animation(duration: 0.2, curve: "easeOut")`. A view that appears or disappears: `.transition(.fade)`. List rows: `.transition("fade")` (a removed row `"|fade/0.1/easeOut"`) and the change inside `withAnimation(0.2)` (app hosts also animate structure for 0.2 s unless `meta structuralAnimation = 0`). Never put `.animation` on a list row or banner: it lags behind the list while scrolling. Text that changes: `.contentTransition("textMorph")`; numbers: `Text(…).counter()`, never a scale bump. Buttons and chrome: `.pressScale(1.03)`; rows already have `pressColor(.highlight)`.
10. **Glass is for things that float over content:** close and back buttons, the bottom pill, badges and pills (dark baked glass: `appearance: "dark"`, `tintAlpha: 0.96`, `shadow: false`, `look: "baked"`), and controls over full-bleed media such as a map. Rows, cards and lists are never glass.
11. **Padding is inside** a view's background, glass and frame, whatever the order. Space outside is `.margin(…)`: `.margin(h: 20)` insets a custom card, list or pill from the page edge.
12. Every user-visible string is `l10n("Key")` (snippets use plain text for brevity). Everything a test or the user taps has an `.id`.
13. Check light and dark: `loom shot <screen> --dark out.png`, or `loom_render` with theme `Night`.
14. **Bars over scrolling content are blurred, never filled.** A custom header or a title bar that appears on scroll is a `variableBlur` backdrop, `BarFade` and a 14 pt medium title, with glass chrome buttons on top. The content scrolls under it. Don't use a solid `.card` fill with a divider. End a list that stops above a bottom panel with a short fade into the page instead of a line. See the snippet "Header over scrolling content".
15. **Back is a glass circle like close:** `ImageButton(image: "icon.navigationBack", width: 36, height: 36, scale: 1.03, hardImage: true).glass(radius: 18)`, 10 pt from the edge.
16. **Nothing tappable lies over a scroll view.** A transparent full-size tap area above a `ScrollView` takes its wheel and trackpad events, so the list stops scrolling. This includes a `Rect().onTap`, an overlay and a `Slideshow`'s prev/next halves. Keep tap areas outside the scroll's frame: for example, `Slideshow(tapTop:)` starts the halves below a list.
17. **Chrome buttons use the text colour.** Back, close, compose, options and Edit draw in `.text`, not the accent; the accent is for primary actions, links and selection. Tint a template icon with `ZStack { Image(name).opacity(0) }.background(.text).mask(image: name)`, never by masking a `Rect` that fills the button (it stretches the icon).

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

### Settings page as a description

The page above with the kit: the same views, pixels and cost. Rows of other kinds render in `slot row(r)`.

```loom
state notify = true
state sound = "Note"
on toggle(id) { if id == "notify" { notify = !notify } }
on open(id) { sound = id == "sound" ? "Chime" : sound }
SettingsPage(sections: [
    ["header": "Notifications", "footer": "Applies to new messages.", "rows": [
        ["kind": "switch", "id": "notify", "title": "Show notifications", "on": notify],
        ["kind": "link", "id": "sound", "title": "Sound", "value": sound]]],
    ["inset": 34, "rows": [
        ["kind": "icon", "id": "privacy", "title": "Privacy", "value": "icon.settingsPrivacy"],
        ["kind": "icon", "id": "data", "title": "Data and Storage", "value": "icon.settingsStorage"]]],
    ["rows": [["kind": "action", "id": "reset", "title": "Reset", "color": "red"]]]
]) {
    slot row(r) { Row(id: r.id) { RowIcon(name: r.value); RowTitle(text: r.title); Spacer(); RowNext() } }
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

### Header over scrolling content

```loom
ZStack(alignment: .topLeading) {
    ScrollView {
        VStack(spacing: 0) {
            Spacer().frame(height: 56)
            Card {
                for i in range(30) key i {
                    VStack(spacing: 0) { if i > 0 { RowSeparator() }; LinkRow(title: "Row \(i)", id: "r\(i)") }
                }
            }
            Spacer().frame(height: 20)
        }
    }.fillWidth().fillHeight()
    ZStack(alignment: .topLeading) {
        ZStack {}.frame(height: 50).fillWidth().backdrop(material: "variableBlur", blur: 1, fade: "bottom", edgeSize: 30)
        BarFade(height: 50)
        VStack(spacing: 0, alignment: .center) { Text("Title").font(size: 14, weight: .medium).color(.text).lineLimit(1) }.pixelCenter().frame(height: 50).fillWidth()
        ImageButton(image: "icon.navigationBack", width: 36, height: 36, scale: 1.03, hardImage: true).glass(radius: 18).margin(leading: 10, top: 7).id("back")
    }.frame(height: 50).fillWidth()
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
    SearchField("Search", text: $query).margin(h: 20, v: 10)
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

## Guidelines: good and bad UI

What good and bad UI look like in this app, from the team's experience: principles, layout, motion, glass, anti-patterns and the self-review checklist. Read it before any UI work.

{{guidelines}}

## Snippets: copy-ready recipes

{{snippets}}
