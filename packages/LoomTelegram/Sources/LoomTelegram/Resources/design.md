# Telegram UI guidelines

How Telegram screens look and which prelude components and values make that look. The tables are measured from the prelude, the theme and the app's 713 screens by `tools/loom/design-guide.py`; every snippet compiles with the Telegram prelude (a test checks it). One section: `loom docs design <heading>`, for example `loom docs design snippets`. Prelude sources: `loom docs prelude`; the people-facing guide is `docs/loom/design/README.md`.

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
16. **Nothing tappable lies over a scroll view.** A transparent full-size tap area above a `ScrollView` takes its wheel and trackpad events, so the list stops scrolling. This includes a `Rect().onTap` and an overlay. Put the tap on the view that holds the list, as `Slideshow` does with its slide, or keep the tap area outside the scroll's frame.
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
    Media("frames:app.duck_empty:once").frame(width: 120, height: 120)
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

| What | Most used (×screens) |
|---|---|
| top-level view | `ZStack` ×132, `FormPage` ×72, `SettingsPage` ×57, `VStack` ×47, `ScrollView` ×46, `Screen` ×43, `FillScreen` ×42, `InfoSheet` ×27 |
| `meta` | `presentation = "modal"` ×248, `background = "clear"` ×210, `acceptsFocus = false` ×176, `closeButton = true` ×157, `structuralAnimation = 0` ×126, `returnKey = "primary"` ×120, `buttonState = "button"` ×74, `priority = "medium"` ×73, `height = 300` ×57, `widthState = "width"` ×56 |

## Components

The prelude components the screens use most (parameters with defaults; `{ … }` takes content). Full sources: `loom docs prelude`.

| Component | Screens using it |
|---|---|
| `Card(trailing = 1) { … }` | 175 |
| `SectionGap()` | 142 |
| `RowSeparator(inset = 0)` | 129 |
| `Row(id, height = listRowHeight, enabled = true) { … }` | 109 |
| `ImageButton(image, width = 0, height = 0, background = "", hover = "", …)` | 92 |
| `RowTitle(text, color = "text", enabled = true)` | 92 |
| `FormPage(sections: [PageSection], ready = true) { … }` | 72 |
| `Footer(text, selectable = false, bold = true, tight = false)` | 59 |
| `TextButton(title, size = 13, weight = "regular", color = "accent", background = "", …)` | 59 |
| `SettingsPage(sections: [PageSection], ready = true, gap = sectionGap, table = false) { … }` | 58 |
| `Header(text, selectable = false, tight = false, table = false)` | 57 |
| `PeerRow(id, avatar, title, status = "", statusColor = "secondary", …)` | 50 |
| `FillScreen(bottom = 20) { … }` | 47 |
| `Screen() { … }` | 45 |
| `RowNext(gap = 6)` | 39 |
| `RowSpinner(size = 16, color = "grayIcon")` | 32 |
| `RowIcon(name)` | 29 |
| `InfoSheet(blocks: [InfoBlock], card = false, bottom = 20, ready = true, clear = false, …) { … }` | 27 |
| `Checkbox(selected, selectedImage = "icon.chatToggleSelected", unselectedImage = "icon.chatToggleUnselected", role = "checkBox")` | 26 |
| `ActionRow(title, id, color = "accent", enabled = true, pending = false)` | 24 |
| `InputRow(text, id, placeholder = "", limit = 0, secure = false, …)` | 22 |
| `LoadingRow(height = 42)` | 22 |
| `RowValue(text)` | 22 |
| `SwitchRow(title, on, id, enabled = true, controlled = false, …)` | 21 |

## Colors

| Token | Day | Night | Screens | Uses |
|---|---|---|---|---|
| `.text` | #000000 | #ffffff | 216 | 530 |
| `.secondary` | #999999 | #b1c3d5 | 196 | 485 |
| `.accent` | #2481cc | #2ea6ff | 123 | 266 |
| `.card` | #ffffff | #18222d | 108 | 177 |
| `.listGray` | #6d6d71 | #b1c3d5 | 61 | 101 |
| `.accentText` | #ffffff | #ffffff | 57 | 84 |
| `.white` | #ffffff | #ffffff | 55 | 130 |
| `.background` | #efeff3 | #101820 | 53 | 82 |
| `.separator` | #eaeaea | #213040 | 45 | 103 |
| `.surface` | #f4f4f4 | #213040 | 43 | 66 |
| `.red` | #ff3b30 | #ef5b5b | 31 | 57 |
| `.highlight` | #f8f8f8 | #161f29 | 25 | 37 |
| `.track` | #e4e4e4 | #213040 | 17 | 19 |
| `.black` | #000000 | #000000 | 11 | 14 |
| `.grayIcon` | #9e9e9e | #b1c3d5 | 9 | 12 |
| `.accentIcon` | — | — | 7 | 9 |
| `.green` | #63da6e | #49ad51 | 6 | 8 |

As `.background`: .card ×163, .accent ×101, .background ×69, .surface ×62, .separator ×35, .track ×18.
As `.color`: .text ×510, .secondary ×469, .accent ×131, .white ×114, .listGray ×101, .accentText ×83.

## Fonts

| Style | Size, weight | Uses |
|---|---|---|
| `.body` | 13 regular | 292 |
| `.row` | 14 regular | 84 |
| `.caption` | 11.5 regular | 56 |
| `.headline` | 13 medium | 8 |
| `.callout` | 12 regular | 7 |
| `.footnote` | 11 regular | 6 |
| `.title` | 15 medium | 6 |
| `.title2` | 14 medium | 2 |
| `.subheadline` | 12 regular | 1 |
| `.largeTitle` | 18 semibold | 0 |

Explicit `font(size:weight:)`: 13 regular ×284, 13 medium ×243, 12 regular ×155, 14 medium ×127, 11 regular ×120, 14 regular ×59, 15 medium ×55, 11 medium ×37.

## Spacing, radii and sizes

| Property | Most used values (×uses) |
|---|---|
| `.cornerRadius(n)` | 10 ×137, 20 ×77, 5 ×62, 15 ×50, 12 ×38, 18 ×36, 14 ×32, 16 ×31 |
| corner `curve:` | continuous ×310, drawn ×12, path ×4 |
| `.glass(radius:)` | 999 ×88, 20 ×68, 18 ×45, 15 ×11, 10 ×8 |
| `.glass(tint:)` | .accent ×35, .card ×8, .background ×2, .backdropTint ×1 |
| `.glass(appearance:)` | dark ×68, light ×19, chrome ×3 |
| `.padding(n)` | 10 ×17, 12 ×10, 8 ×9, 6 ×5, 14 ×3 |
| `.padding(h:)` | 10 ×122, 12 ×32, 8 ×31, 30 ×30, 5 ×29, 16 ×25, 6 ×25, 2 ×23 |
| `.padding(v:)` | 12 ×54, 10 ×32, 3 ×30, 2 ×28, 4 ×28, 5 ×22 |
| `.padding(top:)` | 10 ×91, 2 ×71, 12 ×61, 4 ×48, 20 ×40, 1 ×38 |
| `.padding(bottom:)` | 1 ×68, 2 ×50, 10 ×40, 5 ×38, 12 ×32, 20 ×32 |
| `.padding(leading:)` | 10 ×102, 14 ×77, 16 ×33, 20 ×33, 5 ×19, 8 ×17 |
| `.margin(h:)` | 10 ×8, 12 ×5, 1 ×2, 14 ×2, 2 ×1 |
| `.margin(top:)` | 10 ×60, 5 ×44, 2 ×35, 3 ×32, 8 ×32 |
| `.margin(leading:)` | 10 ×82, 5 ×36, 16 ×26, 14 ×25, 12 ×24 |
| `VStack(spacing:)` | 0 ×708, 2 ×53, 10 ×44, 3 ×32, 4 ×31, 1 ×29, 8 ×26, 6 ×24 |
| `HStack(spacing:)` | 0 ×652, 10 ×131, 6 ×69, 8 ×61, 4 ×59, 5 ×43, 12 ×26, 2 ×26 |
| `Row(height:)` | 40 ×155, 48 ×20, 41 ×9, 50 ×8, 0 ×3, 49 ×3 |
| `RowSeparator(inset:)` | 0 ×144, 46 ×25, 40 ×16, 50 ×14, 38 ×11, 34 ×8 |
| `PeerRow(height:, photo:)` | 50 ×24, 42 ×5, 46 ×4, 48 ×4; photo 36 ×32, 30 ×11, 32 ×10, 50 ×2 |
| `.frame(height:)` | 40 ×316, 30 ×296, 20 ×192, 50 ×184, 10 ×151, 36 ×134, 16 ×112, 24 ×108 |
| square `.frame(width: n, height: n)` | 30 ×138, 40 ×92, 20 ×83, 36 ×72, 24 ×69, 18 ×46, 80 ×46, 16 ×45 |
| modal `meta width` | 340 ×46, 360 ×33, 380 ×30, 300 ×20, 350 ×14, 400 ×13 |
| modal `meta height` | 300 ×57, 400 ×9, 0 ×6, 350 ×6, 500 ×6, 360 ×5 |

## Motion

| Motion | Most used (×uses) |
|---|---|
| `.animation(…)` | animation(duration: 0.2, curve: "easeOut") ×128, animation(duration: 0.2, curve: "easeInOut") ×35, animation(0.2) ×13, animation(duration: 0.25, curve: "easeOut") ×12, animation(duration: 0.2, curve: "linear") ×11, animation(duration: 0.4, curve: "easeInOut") ×8 |
| `withAnimation(s)` | 0.2 ×28, 0.25 ×5, 0.3 ×4, 0.06 ×2, 0.35 ×2, 0.15 ×1 |
| `.transition(…)` | "fade" ×66, "bounce" ×20, "none" ×18, "fade\|fade" ×9, "\|fade" ×5, "fade/0.2\|fade/0.2" ×4, "grow\|shrink" ×4, "none\|fade" ×4 |
| `.contentTransition(…)` | "textMorph" ×30, "fade" ×7 |
| `.pressScale(n)` | 1.03 ×259, 0.95 ×17, 0.96 ×5, 0.85 ×4 |
| `.pressOpacity(n)` | 1 ×322, 0.8 ×5, 0.6 ×3, 0.7 ×2 |
| `.pressColor(…)` | .highlight ×35, .accent ×3, .cardLighter ×3 |
| `meta structuralAnimation` | 0 ×126, 0.2 ×9, 0.3 ×1 |

## Guidelines: good and bad UI

What good and bad UI look like in this app, from the team's experience: principles, layout, motion, glass, anti-patterns and the self-review checklist. Read it before any UI work.

Read this before any UI work: a new screen, a redesign, a mockup, a visual fix or an animation. It records the owner's accepted and rejected designs and the visual bugs agents keep causing, as rules you can check yourself. Run the self-review checklist before you show UI to anyone.

Related documents:
- snippets.md: 14 compiled, copy-ready recipes for these rules.
- `tools/loom/loom docs design`: prelude components, tokens and the values measured from every screen.
- README.md: modal, settings page and empty-state anatomy.
- `loom docs animation`: the motion API.

When this file and an older doc disagree, this file wins. It is newer and comes from the owner's decisions up to 2026-12-15.

### 0. The ten rules broken most often

1. Build from the prelude (`Screen`, `Header`, `Card`, `Row`, `Footer`, `ModalHeader`, `GlassButton`) and the theme tokens. No hex colours for chrome, no home-made cards, rows or buttons.
2. Opaque cards for content. Glass only for things that float over content: chrome buttons, badges, pills and chips, controls over a map or photo.
3. Header and chrome buttons (back, close, compose, Edit) are in the text colour. The accent is for primary actions, links and selection.
4. UI feedback takes 0.2–0.35 s. Anything slower reads as slow.
5. A number changes with `.counter()`. Never a scale bump or bounce.
6. Rows enter and leave through the list's structural animation and a row `.transition`. Never put `.animation` on a list row or banner.
7. Nothing jumps. Reserve heights, keep the modal size, and show "empty" only after loading has finished.
8. Empty states: centred illustration, a short title, one line of help, at most one action, no card.
9. Badge digits are optically centred (`.offsetY(-0.5)` at 11 pt in a 20 pt pill). Check them in a zoomed shot.
10. Check the result in pictures, day and night, narrow and wide, before you call it done.

### 1. Principles

1. **Native, calm, fast.** It is a Mac app. Use centred 14 pt titles, 13 pt body text, grouped cards on a grey page, and keyboard and pointer feedback. Prefer quiet motion that finishes before the user notices it. Don't copy iOS chrome, loud colours or decoration.
2. **Every element earns its place.** Remove the subtitle that repeats the title, the second button, the explanation nobody reads, the divider under a header and the avatar on a button. The owner's changes remove more often than they add: the Saved Messages button lost its avatar, the bot keyboard lost its glass, the folder tabs lost their intro.
3. **The motion is the feedback.** A change shows itself: digits roll, rows slide apart, a pane slides toward the chosen tab, a pressed control scales slightly (`pressScale(1.03)`). Use motion instead of toasts and extra labels, never as decoration.
4. **One strong accent.** One accent-filled element per view at most, usually the primary pill. Everything else uses text, secondary and the grey family. Red is only for destructive actions and real errors.
5. **Glass means "floating".** Content is opaque (`.card` on `.background`). Glass marks things that sit above content: chrome, badges, pills, controls over full-bleed media. Glass on dense or colourful content was rejected.
6. **Reuse before you invent.** Use prelude components, theme tokens, `icon.*` images and `menu_*` Lotties. When a mockup is an iOS screenshot, build the macOS equivalent: opaque cards, a `…` header button instead of a context-menu pill, and no iOS-only chrome (mockups.md). When something is missing, say so; don't add a one-off colour, size or component.
7. **Nothing jumps, nothing flickers.** Layout reserves its final size. State changes keep the container's size. Intros never replay.
8. **Day and night are equal.** Use tokens, check both themes and never draw shadows that only work on white.
9. **Fast beats fancy.** An effect that delays the content (a skeleton held for show, a long intro) or costs main-thread time is a regression, however good it looks.

### 2. Layout

### 2.1 Tokens

Use the prelude constants for these roles. Use the number only when no constant fits the role.

| Constant | Value | Role |
|---|---|---|
| `pageInset` | 20 | Page and modal side inset; `Card` adds it |
| `rowInset` | 14 | Padding inside a row; `RowSeparator` starts here |
| `headerInset` | 34 | Section header and footer text, aligned with the row text inside a card |
| `sectionGap` | 20 | Between sections (`SectionGap()`) |
| `listRowHeight` | 40 | Plain row (`Row`); peer rows 50 with a 36 avatar |
| `cardCornerRadius` | 20 | Cards and inset lists |

Other fixed values: 56 pt modal header, 36 pt chrome circles, 40 pt bottom pill with 20 pt insets, 24 pt row icons followed by 10 pt (`RowSeparator(inset: 34)`), and 46 pt separator inset between peer rows.

### 2.2 Spacing scale

Use **4 · 6 · 8 · 10 · 12 · 14 · 16 · 20 · 30** for gaps and insets between blocks. Small values (1–5, half points) belong only inside a component: a badge's 5 pt side padding, a 2 pt title-to-status gap, the optical offsets in 2.5.
- Title to subtitle: 6. Subtitle to action: 14–18. Between list sections: 20.
- In a stack, put the space between siblings with `spacing:` or `.margin`. Never pad a `Text` to make it taller.
- Padding is inside a view's background, glass and frame. Space outside is `.margin(…)`. Mixing them up gives a field whose background fills the whole width (picture).

### 2.3 Cards and lists

- A section is `Header` → `Card { rows }` → `Footer`, with `SectionGap()` between sections. One level of cards only: no card in a card, and no bordered box inside a card.
- Rows are separated by `RowSeparator`, which never runs edge to edge. The card's corners clip the rows, so put `.clip()` on custom lists (`.background(.card).cornerRadius(cardCornerRadius).clip().margin(h: pageInset)`).
- Use one radius family per screen: 20 for cards, 10–18 continuous for tiles, capsules for buttons and pills. Never mix 6, 8 and 14 on one screen.
- A destructive action is `ActionRow(color: "red")` in its own card at the end.
- Use a lazy `List` in a `ScrollView` for anything that can grow past about 50 rows, and give every loop a `key`.

### 2.4 Alignment

- Titles in modals and bars are centred. List content is leading-aligned. Empty states and heroes are centred.
- `VStack` centres its children by default. Pages and title columns need `alignment: .leading`. An `HStack` with `fillWidth` centres its content; end it with `Spacer()` to align it leading.
- A centred title between unequal side buttons goes in a `ZStack` layer of its own. A `Spacer` on each side shifts it off centre.
- Row text, header text and footer text share one leading edge (34 from the window edge in a card page).
- Values and chevrons align on the trailing edge. `RowValue` gets `.lineLimit(1)` and 16 pt from the title.

### 2.5 Optical centring

Geometric centring is not visual centring for digits, caps and glyphs in small shapes.
- **Badge digits:** 11 pt digits in a 20 pt pill sit `.offsetY(-0.5)`, and 12 pt digits in the folder badge sit `-1`. The owner checked this in zoomed shots.
- **Digits in circles** (calendar days, media previews): `TextButton` centres the font's line box, so digits sit about 2 pt high. Correct them with `textOffsetY:`.
- **Icons in circles:** use `pixelCenter("round")` on the container so a 17 pt icon in a 36 pt circle lands on whole pixels instead of blurring.
- **Check:** render the element at 4× (`.scale(4)` on a wrapper in a scratch document, then `loom shot`) and compare the space above and below the ink, not the box.

### 2.6 Type

- Row 14 (`.row`), body 13 (`.body`), captions 11.5 (`.caption`), modal and bar title 14 medium, empty-state title 15 medium, hero 20–22 medium.
- No bold 19+ left-aligned titles, and nothing above 22 outside a hero.
- Weights are regular, medium and semibold. Bold is rare (some 11 pt badge digits).
- Secondary text is `.secondary` in cards and `.listGray` on the page background. On glass over a wallpaper, use `"text@0.7"`: plain secondary disappears on bright wallpapers.
- Numbers that change or line up get `.monospaced("digits")`. `.counter()` does this for you.

### 2.7 Empty, loading and error states

- **Empty:** centred on the page background, never in a card. Use the duck (`Media("frames:app.duck_empty:once")`, 100–120) or a feature sticker, a title of two to five words (15 medium), one line of help (13 `.secondary`, max width about 300) and at most one action, a text-only glass pill or a `Card { ActionRow }`. Snippet 3.
- **Loading:** a centred `Spinner()` (28–36) in the same box. Use a skeleton only where it pays off (3.6).
- **Error:** the same centred state with a title and what to do next. Never a lone red sentence. Field errors go under the field (`InputError`).
- **Same box for all three.** Loading, empty and results share one fixed or minimum height, so switching states never resizes the modal or moves the page. Snippet 4.
- **Loading after a tap stays in the control that started it**: a button (2.10), a row, a switch, the row a menu came from, or the tapped link (2.11). Never a full-window progress.
- **Never show "empty" while loading.** Show the empty state only when the data says ready and empty (`items.ready && count(items.rows) == 0`). Several bugs flashed "nothing here" or "Deposit Funds" for a frame before the data came.

### 2.8 Modals and sheets

- Let the host draw the chrome: `meta presentation = "modal"`, `meta closeButton = true`, `meta button = "Key"` with `on primary()`, `meta width` 340–420. Close is a 36 pt glass circle on the left. There is no Cancel button and no second title in the content.
- An info sheet with no cards is entirely `card` coloured (`meta background = "card"`, `meta modalBackground = "card"`). It has a hero, a two-line title and at most three option lines. Snippet 2.
- Content scrolls under a blurred header (`variableBlur` + `BarFade`). Never use a solid bar with a divider.
- A primary action is one full-width accent glass pill at the bottom. A secondary action is a neutral chrome pill or a centred accent text link above it.
- Don't add `meta` keys, inset overrides or modal subclasses to make content fit. Modal content starts at 46 pt.

### 2.9 Avoid

| Avoid | Do instead |
|---|---|
| Walls of text (three or more lines of explanation) | One line; the rest behind a link or an info sheet |
| Nested cards, bordered boxes in cards | One card level; separators inside |
| Inconsistent radii (6, 8, 14 on one screen) | 20 cards, continuous tiles, capsule buttons |
| Ad-hoc colours (`#3478F6`, `#888`, `NSColor` literals) | Theme tokens; `color(.accent, 0.12)` for tints |
| System-looking sheets (left bold title, rectangular blue buttons) | Modal anatomy above |
| Rectangular 4–10 pt radius filled buttons in a page | `ActionRow`, a capsule pill, or a bar button |
| Accent-coloured chrome icons | Text colour (4.6) |
| A divider under every header | Spacing; a blurred bar over scrolling content |
| Copied iOS details (transparent tables, context-menu pills) | Opaque cards, `…` menu button |
| A full-window progress over a write | The wait in the control that started it (2.10, 2.11), or `pendingToast` when nothing on screen started it; `showModalProgress` and `ui.progress` are deleted and `tools/lint-modal-progress` fails on any use |
| A library that shows a toast or an alert, calls `tooltip(for:)` or builds a `ContextMenu` for a document | The document shows it with `ui.toast`, `await ui.confirm`/`ui.ask`, `ui.tooltip` or `ui.menu` (§9); `tools/lint-swift-ui` fails on any use of the deleted toast and alert helpers and when a menu or tooltip count grows |
| A dimmed, disabled control while it waits | `.busy(cond)`: same look, no input, VoiceOver hears Loading (2.11) |

### 2.10 Loading in buttons

A write that one button starts shows its wait in that button. The owner's decision: no full-window progress, and buttons use the engine's `InfiniteProgress` arc, the same look everywhere.

- **Look:** `ButtonSpinner` replaces the title in place, and the button keeps its size. It draws in the button's ink: `accentText` on accent or red glass, `text` on chrome pills and the bar Done pill, `accent` on plain text buttons. It's 18 pt with a 2 pt line in 36–44 pt pills and 12–14 pt with a 1.5 pt line in small pills.
- **Timing:** taps stop at once, and the title gives way to the spinner only after 0.25 s, with a 0.15 s fade. A call that ends sooner never flashes a spinner.
- **The rest stays usable.** Lock only what would conflict with the write (the days of a calendar being cleared). Everything else keeps working.
- **Success** keeps the spinner until the screen closes or moves on. **Failure** gives the title back and shows the same alert or toast as before.
- **VoiceOver:** a pending button keeps its label and reads "Loading" as its value (`ButtonSpinner` carries it). The modal footer and the page Done pill also announce "Loading" when the spinner appears and "Done" when the wait ends on a screen that is still in front with no alert over it.
- **How:** in a modal, put `"loading": true` in the `meta buttonState` record. On a page, put it in `meta doneState`. In the document, use `TextButton(…, loading:)` or wrap a custom label in `ButtonLoading(loading:) { … }`. Guard the handler with your own flag (Return still reaches `on primary()` and `on done()`), `await lib.fn(args)` directly, and catch the error. Closing the screen cancels the call, and a `call.complete` function has no 60 s timeout. Snippet 15.

### 2.11 Loading in rows, switches, menus, chains and links

Every write waits in the control the person used, with the same `InfiniteProgress` arc and the same 0.25 s delay as buttons (2.10). There is no full-window progress for any of them.

- **Rows.** A row that runs a write (Delete All Cloud Drafts, Terminate All Other Sessions, Disconnect All Websites) keeps its title. Its trailing accessory (arrow, value, check) gives way to `RowSpinner()` (16 pt, `grayIcon`, 1.5 pt line), and the row goes inert without dimming. Kit rows take `"pending": true` (`action`, `link`, `value`, `check`, `selector`, `switch`); their `"loading"` stays the plain spinner of a row whose data is still loading. `ActionRow`, `SelectorRow`, `SwitchRow`, `PeerRow`, `InviteLinkRow` and `InviteLinkBox` take `pending:`. A custom row wraps its accessory in `RowTrailing(pending:) { … }` and adds `.busy(pending)`. Snippet 16.
- **Switches.** The switch flips at once, then waits: it is controlled, inert, and a 14 pt spinner shows to its left after 0.25 s. A failure flips it back and shows the standard error. If the data doesn't change until the server answers, hold the shown value in a state slot until the data agrees (`channel.admins` anti-spam); if the engine updates it at once, show the data (`sessions.session` acceptance). telegram-ios flips without a spinner; ours adds the delayed spinner so a slow server is visible.
- **Menus.** A menu item that runs a write closes the menu at once (menus always do). The wait shows on what opened it: the row whose menu picked a value (`settings.sessions` If Inactive For) or the item the menu belongs to (`invite.links` Revoke and Delete). Keep the id of the waiting item in one state slot (`busy = id`) and pass `pending: busy == item.id`. A Swift-built `ContextMenu` item hands its write to `inlineProgress(signal, progress: handle, window:)` with the anchor's `InlineProgress`; when nothing on screen opened it, `pendingToast(signal, for: window)` shows a 44 pt spinner pill at the top of the window that doesn't block it.
- **Chains** (check, then confirm, then write; upgrade, then link): one pending state from the first request to the last. In a document, set the flag before the first `await` and clear it after the last one or in `catch`. In Swift, take one `InlineProgress.hold()` for the whole chain. The control never comes back between automatic steps. A question in between (an alert) gives it back while it asks, and the answer starts the wait again on the same control (`channel.discussion`: upgrade, history, link).
- **Links.** A link opened from chat waits on the link itself, as in telegram-ios: 0.1 s after the tap the tapped text (a link, a mention, a forwarded name) gets a soft sweep until the link resolves, and a link preview block or a URL button of a bot keyboard sweeps in place. Swift passes the handle with the link: `execute(inapp: link, progress: progress)`, or `InlineProgress.during(progress) { … }` around code that can't take a parameter (it reads `InlineProgress.current`). A new tap or closing the chat cancels the pending link. A caller with no handle gets the toast (`pendingToast`). Reply quotes and callback buttons follow when the chat screen moves to Loom.
- **Busy, not disabled.** `.busy(cond)` keeps the control's look and drops taps, keys, menus and accessibility presses on its subtree. VoiceOver hears "Loading" once the wait passes 0.25 s and "Done" when the last busy control on the view comes back. Keep `.disabled` for things that can't be used at all.
- **One at a time.** Guard every handler with the flag, because Return, menus and repeated events still reach handlers. Independent rows may wait together (one id each) only when their writes can't conflict.
- **Errors.** The control comes back first, then the site's old error: the same alert text, or `l10n("UnknownError")` where the old code showed nothing. Never leave a failure silent: a control that just comes back looks as if nothing happened.
- **Cancel and money.** Closing a screen cancels its writes, and `"cancelled"` reaches `catch` silently. Money writes (payments, Stars, gifts, transfers, wallet) are never cancelled that way: the modal sets `meta closable = "slot"` and clears the slot while the write runs, so Escape, the close button and closing all modals do nothing, and the primary button keeps its spinner until the write ends.

### 3. Motion

### 3.1 Durations

| Kind | Duration | Example |
|---|---|---|
| Press, hover, toggle | instant to 0.2 s | `pressScale(1.03)`, `pressColor(.highlight)`, switch |
| State change of one view | 0.2–0.25 s | `.animation(duration: 0.2, curve: "easeOut")` |
| Insert, remove, expand | 0.2–0.3 s | `withAnimation(0.25)`, structural 0.2 |
| Removal under sliding rows | 0.1 s fade | `.transition("\|fade/0.1/easeOut")` |
| Pane or folder switch | 0.3 s soft spring | `slideRightFade/0.3/spring` |
| Badge appear and disappear | 0.4 s in, 0.18 s out | `softGrow@0.4/0.4/spring\|softShrink@0.4/0.18/easeIn` |
| Sequenced reveal (12 rows) | about 0.4 s in all | each row 0.22–0.48 s, accelerating |
| One-off moments (login dissolve, gift craft) | longer allowed | only where the user waits on purpose |

The owner repeatedly asked for faster motion and harder acceleration. A first load that took 0.7 s or more was «долго» ("too long"). When in doubt, take the shorter value.

### 3.2 Curves

- **Ease out** for anything that answers the user: it starts at full speed, so the response is immediate. The download control's ease-in-out held the arrow still for about 150 ms after a click, and it was changed to ease-out.
- **Ease in** for reveals that should feel as if they accelerate into place, and for exits. The chat list pen reveal runs on `easeIn`, each row a little faster than the one before (`penDuration(i) = max(0.22, 0.48 - i * 0.03)`). A linear reveal was rejected.
- **Springs** only with little or no bounce: the soft spring (`curve: "spring"`, `/spring` on a transition side), `softGrow`/`softShrink` (overdamped), or `animation(spring: 0.3, bounce: 0.1)`. Don't use `.bouncy`, `.bounce` or `springGrow` for UI chrome.
- **Never linear** for UI except progress that tracks real time.

### 3.3 Numbers and text

- Counts, balances and timers: `Text("\(n)").counter()`. Only the changed digits roll, up when the number grows and down when it shrinks. It is tabular, so nothing shifts. Removing a `keyframes(scale: [1, 1.18, 1])` bump was an explicit owner decision: «без баунса» (no bounce).
- A word or label that changes: `.contentTransition("textMorph")`. Whole integer labels may use `"pushNumeric"`.
- A badge that changes width (9 → 10) animates its frame with `.animation(duration: 0.25, curve: "easeOut")` on the badge. This is fine because the badge is a leaf, not a row.

### 3.4 Lists: structural animation, never per row

- App hosts animate structural changes of every update for 0.2 s (`meta structuralAnimation`). Changes made by the document go inside `withAnimation(0.25) { … }`. Rows that are inserted or removed need a `.transition` to animate.
- **Never put `.animation(…)` on a list row, a banner or any view the host moves.** It animates every frame change the list makes to that row, including scroll and overscroll corrections, so the row lags behind its neighbours. `.animation` belongs on a leaf whose own content changes (a badge, a chevron) or on a container that animates its own height in a static page (snippet 11). Chat-list banners had a `softGrow` plus `.animation(0.32)` and trailed the list during overscroll. The fix was to delete both and let the structural animation bring them in.
- A removed row fades out in 0.1 s (`.transition("|fade/0.1/easeOut")`), so the rows sliding into its place never draw over it.
- A banner or row inserted at the top slides the rows below down. It never pops in while they jump.
- Rows that appear because the user scrolls never animate. A row that comes from off screen appears in its slot. It never slides in from an edge.
- Keep a row in one keyed loop. Moving an item between two `for` loops (pinned → rest) creates a new element and replays its transition or intro, which flickers.

### 3.5 Transitions: which one when

| Transition | Use for | Not for |
|---|---|---|
| `.fade` / `"fade/0.2\|fade/0.12"` | State swaps in one place (loading → results), overlays, inline errors | Rows that should push others apart (the structure does that) |
| `"\|fade/0.1/easeOut"` | Removed rows in a list that closes the gap | |
| `"softGrow@0.4/0.4/spring\|softShrink@0.4/0.18/easeIn"` | Small floating things: badges, pills, the scroll-down button | Large cards, rows, banners |
| `slideRightFade` / `slideLeftFade` `/0.3/spring` | A pane switched by tabs, toward the chosen tab's side (snippet 12) | Content without a spatial order |
| `contentTransition("pushFromRight")` on a clipped container | Paged content in a fixed box | Text (use `textMorph`) |
| `matchedGeometry` | A thumbnail that becomes a viewer, a selection pill moving between tabs | Unrelated views |
| `grow`, `springGrow`, `.bounce`, `.pop` | Avoid in new UI: visible overshoot reads as toy-like, and the owner removes bounces | |

### 3.6 Morphs, skeletons and intros

- **A skeleton helps** only when the wait is visible and the skeleton has the real content's shape. It must appear at once, with no fade in, and must not delay the content. Accepted: the chat list, global search and news channels, as cursive handwriting with one shimmer wave and a pen that writes each row in. Avatars appear only when the pen reaches their row.
- **A skeleton hurts** when it slows the open, slides or fades in, or shows content the real screen won't show. The chat history skeleton slid in from the left (it was published before the list had a size), faded in, showed outgoing bubbles (a loading chat starts with incoming ones), and its Debug hold made opening slow. The owner turned it off: «давай без него, просто как раньше по центру прогресс» ("let's go without it, just the centred progress as before"). Chat history shows the centred spinner.
- **Never hold or delay real data to show off an effect**, not even in Debug.
- **Intros play once per screen.** A per-item intro (`keyframes(opacity: intro ? …)` on folder tabs) replays when the items regroup and flickers. The folder bar has no intro. Give a one-time entrance to one hero element, not to every item.
- **Morph shapes stay soft.** Path morphs between very flat ellipses read as sharp lenses, which was rejected. Keep moderate rounded corners and the same structure on both ends.

### 3.7 Reduce Motion

`import motion` and `state reduced = false from motion.reduced()`. When `reduced` is true:
- Entrances and keyframe intros are skipped: `keyframes(opacity: reduced ? [] : [0, 1], …)`.
- Slides become cross-fades (snippet 12). Folder switching becomes instant.
- Particles and dissolves fall back to a fade.
- `textMorph`, `stream` and `pushNumeric` already cross-fade by themselves.
- Lotties play once or show `:still`.

### 3.8 Cost

Animations run in Core Animation: curves, springs, transitions, keyframes, counters. Never drive motion from state that changes every frame. Use `keyframes`, `scrub(by:)` or a scroll offset binding instead. Never animate with a timer that rewrites state at 60 Hz, unless it only advances a sequence in a few steps, as the pen reveal's 0.04 s ticks do.

### 4. Glass

### 4.1 When to use it

| Yes | No |
|---|---|
| Modal and bar chrome: close, back, `…`, text buttons (`ModalHeader`, `BarBack`, `BarTextButton`, `GlassButton`) | Rows, cards, lists, sections, page backgrounds |
| The bottom primary pill (`tint: .accent`) and secondary pill (`appearance: "chrome"`) | Bot keyboards and other dense button grids («убого», "pathetic": rejected after several tries) |
| Unread and count badges, OPEN, JOIN CALL, pinned and share buttons, scroll-down | Text-heavy panels |
| Controls floating over full-bleed media: map, photo, video (location preview) | A glass card on a plain grey page with nothing behind it worth seeing |
| A card over a wallpaper (the paid chat empty card, `tint: .card, tintAlpha: 0.62`) | Anything that needs a coloured rim to separate it from its neighbours |
| Menus and context-menu chips | |

### 4.2 Baked or live

- **Live glass** (`.glass(radius:, interactive: true)`) is a hosted native view. Use it for a few large or pressable shapes: chrome buttons, pills, floating controls.
- **Baked glass** (`look: "baked"`) is one shared bitmap with no per-frame cost. Use it for many small static shapes: badges, chips, price pills, list pills.
- Many live glass shapes in one area go in a `glassGroup(spacing: 0)`: one backdrop pass (`loom docs hosting` lists what can join).

### 4.3 The light-theme rim pitfall

The light baked variant has a near-opaque white rim plus a shadow. On a white card it reads as a second, doubled ring around the badge. Badges and pills use the **dark** baked glass in both themes, with `tintAlpha: 0.96` and no shadow. It keeps a soft top-lit edge and a solid colour (picture). The bot keyboard was rejected for the same reason: «цвет рамки все равно плохой» ("the rim colour is still bad").

### 4.4 Badge recipe

```loom
HStack(spacing: 0) {
    Text("12").font(size: 11, weight: .medium).color(.accentText).lineLimit(1).padding(h: 5).offsetY(-0.5).counter()
}.justify(.center).pixelCenter("round").frame(minWidth: 20, height: 20).cornerRadius(10)
    .glass(radius: 10, tint: .accent, tintAlpha: 0.96, appearance: "dark", border: true, shadow: false, interactive: false, look: "baked")
    .animation(duration: 0.25, curve: "easeOut").transition("softGrow@0.4/0.4/spring|softShrink@0.4/0.18/easeIn")
```

The fill follows the meaning: `.accent` (or `chatBadge`) for active, `chatBadgeMuted` for muted. The ink is `accentText` or `card`. Snippet 5 has it in context.

### 4.5 Button recipes

```loom
VStack(spacing: 12, alignment: .center) {
    ImageButton(image: "icon.glassClose", width: 36, height: 36, scale: 1.03, hardImage: true).glass(radius: 999, appearance: "chrome", interactive: true).id("close")
    ModalWideButton(title: "Continue", color: "accentText").glass(radius: 999, tint: .accent, interactive: true).margin(h: pageInset).id("primary")
    ModalWideButton(title: "Not Now", color: "text").glass(radius: 999, appearance: "chrome", interactive: true).margin(h: pageInset).id("secondary")
    HStack(spacing: 0) { Text("Open in Maps").font(size: 14, weight: .semibold).color(.accentText).lineLimit(1) }
        .padding(h: 22).frame(height: 44).glass(radius: 22, tint: .accent, tintAlpha: 0.85, interactive: true).id("floating")
}.padding(v: 20).fillWidth().background(.background)
```

- Chrome circle: 36 pt (modal) or 40 pt (bar, floating), `appearance: "chrome"`, icon in the text colour.
- Primary: full-width 40 pt capsule, `tint: .accent`, 13 pt medium `accentText`.
- Secondary: the same capsule in `appearance: "chrome"` with `.text` ink.
- Floating over media: 40–44 pt capsules, kept clear of the media's own marks (the Maps legal text and zoom controls).
- `interactive: true` already gives the press spring. Don't add `pressScale` to interactive glass.

### 4.6 Text-colour chrome

Back, close, compose, new contact, options, apps and Edit draw in `.text`. Coloured status icons (proxy) keep their own colours. Tint a template icon with the mask recipe in 5.4 and snippet 8. Bar text buttons (`BarTextButton`, `ModalTextChrome`) are already in `text`.

### 5. Anti-patterns

Each entry gives the symptom, the cause and the fix. Most come from real commits in December 2026.

### 5.1 A row or banner lags behind the list during scroll

- **Cause:** `.animation(…)` (and often a `transition`) on the row's root, so every frame change the list makes is animated.
- **Fix:** delete the row's `.animation`. Keep at most an exit fade, and let the structure animate it.

```loom
state items = [["id": 1, "t": "Birthday"]]
List(spacing: 0) {
    for it in items key it.id {
        Text(it.t).padding(h: 14, v: 12).fillWidth().background(.card).transition("|fade/0.1/easeOut")
    }
}
```

### 5.2 Content slides in from the top-left when a screen opens

- **Cause:** the layout was published, or animated, before the view had its size, so frames animate from zero.
- **Fix:** render the content only once the viewport is known, and don't animate the first layout.

```loom
state viewport = ["width": 0, "height": 0]
ZStack(alignment: .topLeading) {
    if viewport.width > 0 {
        Rect().background(.card).frame(width: viewport.width - 40, height: 80).margin(leading: 20, top: 20)
    }
}.fillWidth().fillHeight()
```

### 5.3 Hosted media shows through a skeleton or an overlay

- **Cause:** a native `Media` view (Lottie, avatar story ring, sticker, player) is a subview above Loom's layers. It ignores the opacity and masks of its Loom ancestors.
- **Fix:** create it conditionally instead of fading it. Mark Loom content that must cover natives with `.aboveNatives()`, or `meta aboveNativesInScrolls = true` inside scroll views.

```loom
state shown = false
ZStack {
    if shown { Media("frames:app.duck_empty:loop").frame(width: 50, height: 50) }
    Rect().background(.card).frame(width: 60, height: 60).cornerRadius(30).aboveNatives()
}
```

### 5.4 A tinted icon is stretched or huge

- **Cause:** `Rect().fillWidth().fillHeight().mask(image:)`, or a `.frame` on the masked box itself, stretches the icon to the button size. The forum back arrow came out huge.
- **Fix:** let an invisible `Image` size the box, mask that box, and frame a wrapper.

```loom
Button {
    ZStack { Image("icon.composeNewChat").opacity(0) }.background(.text).mask(image: "icon.composeNewChat")
}.frame(width: 30, height: 30).justify(.center).pressScale(1.03).pressOpacity(1).id("compose")
```

### 5.5 A number bounces when it changes

- **Cause:** `.keyframes(scale: [1, 1.18, 1], restart: count)` on a badge.
- **Fix:** remove the bump and roll the digits.

```loom
state count = 3
Text("\(count)").font(size: 11, weight: .medium).lineLimit(1).counter().onTap { count += 1 }.id("count")
```

### 5.6 An intro replays and the items flicker

- **Cause:** per-item intro keyframes tied to state, or an item moving to another keyed `for`, which makes a new element.
- **Fix:** no per-item intros. Keep each item in one loop and let the structure move it.

### 5.7 The badge has a doubled ring in the light theme

- **Cause:** light baked glass: a near-opaque white rim and a shadow.
- **Fix:** `appearance: "dark"`, `tintAlpha: 0.96`, `shadow: false` (4.4).

### 5.8 The removed row is drawn over by the rows sliding up

- **Cause:** the exit fade was as long as the slide.
- **Fix:** `.transition("|fade/0.1/easeOut")` on the row.

### 5.9 A field or card fills the whole width despite its "inset"

- **Cause:** `.padding(h: 20)` on a view with a background, glass or frame puts the space inside it.
- **Fix:** use `.margin(h: pageInset)`.

```loom
state query = ""
SearchField("Search", text: $query).margin(h: pageInset, v: 10)
```

### 5.10 "Nothing found" flashes before the results

- **Cause:** "empty" was decided from a list that hadn't loaded yet.
- **Fix:** keep loading and empty apart.

```loom
state items = ["ready": false, "rows": []]
VStack(spacing: 0, alignment: .center) {
    if !items.ready { Spinner().frame(width: 28, height: 28) }
    else if count(items.rows) == 0 { Text("Nothing found").font(size: 15, weight: .medium).color(.text) }
}.frame(height: 240).fillWidth()
```

### 5.11 The modal or page jumps when data arrives

- **Cause:** a loading row, empty state or lazy list had a different height from the content.
- **Fix:** give the box its final height (`frame(height:)` or `frame(minHeight:)`). Give lazy rows fixed heights (`runtime.rowHeightHint` in hosts, and a fixed `frame(height:)` per row).

### 5.12 A bar appears in only one theme

- **Cause:** a hard-wired fill (a white strip under a dark picker) or a shadow tuned for white.
- **Fix:** use a clear background or tokens. Shoot both themes.

### 5.13 Lists stop scrolling over a slideshow or tap area

- **Cause:** a transparent full-size tap target above a `ScrollView` takes its wheel events.
- **Fix:** put the tap on the view that holds the scroll view, as `Slideshow` does with its slide, or keep the tap area outside the scroll's frame.

### 5.14 Glass where it doesn't belong

- **Cause:** glass on content that doesn't float: the bot keyboard buttons, cards on a plain page, rows.
- **Fix:** the original opaque look, plus `pressScale(1.03)` and a light press highlight. The bot keyboard ended there.

### 5.15 A slow, linear or bouncing reveal

- **Cause:** a reveal of 0.7 s or more with a linear or ease-out curve, or a spring with visible overshoot.
- **Fix:** make the whole sequence at most about 0.4 s and use `easeIn` per step, with steps getting faster toward the end.

### 6. Snippets

snippets.md has 15 compiled recipes:
1. Settings section
2. Info sheet
3. Empty state
4. Inline states that keep their size
5. Glass badge with a rolling counter
6. List insert and remove
7. Floating glass controls over full-bleed content
8. Header with text-colour buttons
9. Navigation bar
10. Changing numbers and labels
11. Expand and collapse
12. Pane switch toward the chosen tab
13. Skeleton that hands over to content
14. Entrance with Reduce Motion
15. Loading in a button

`loom docs design` has more: a modal with the host header, a panel with its own header, a header over scrolling content, and peer rows. Start from the closest one and change as little as possible.

Reference screens worth copying:

| Pattern | Screen |
|---|---|
| Badges, banners, removal, pen reveal | `chatlist.list.loom` |
| Folder tabs, badge with counter | `chatlist.folders.loom`, `main.tabbar.loom` |
| Search start empty state | `chatlist.search.loom` (`SearchStart`) |
| Floating glass over a map | `location.preview.loom` |
| Glass card over a wallpaper, Reduce Motion | `chat.history.empty.view.loom` |
| Info sheet | `stars.auction.info.loom` |
| Pane slide toward a tab | `share.modal.loom` (`paneTransition`) |
| Modal with hero, details card and pill | `wallet.transaction.loom` |

### 7. Self-review checklist

Run this before you show UI to a person. A first render is never the one to hand over.

**Pictures**
- [ ] Live: edit the checkout `.loom`, then `tools/tgdev/tgdev screens` and `tools/tgdev/tgdev shot --window <id> -o /tmp/x.png`. Read the PNG.
- [ ] Both themes, narrow and wide: give the document a `<id>.mock.json` with scenarios such as `{"width": 320}` and `{"width": 900}`, then run `tools/loom/loom shot <id> --all /tmp/shots`, which renders every scenario light and dark. A scratch file needs `--repo .` for the Telegram theme and icons.
- [ ] Zoom small things (badges, icons in circles) to 4× and check the optical centre.

**Rules**
- [ ] Only prelude components and tokens; no hex for chrome, no new sizes.
- [ ] Insets 20/14/34, gaps 20, values from the scale, one radius family.
- [ ] One card level, no walls of text, at most one accent-filled element.
- [ ] Chrome in the text colour; glass only on floating things; badges in dark baked glass.
- [ ] Empty, loading and error states centred, in one box of fixed size, no card.
- [ ] A write started by a button spins in that button, after 0.25 s, with taps blocked at once; no full-window progress.
- [ ] Every string is `l10n`, every tappable element has an `.id` and an accessibility label.

**Motion.** Record it with `tgdev shot` in a loop, or reason through every state change:
- [ ] First open: nothing slides in from an edge or the origin, and nothing fades in that should simply be there.
- [ ] Reopen, regroup and reload: no intro replays.
- [ ] Insert, remove and move: neighbours slide, the removed row fades in 0.1 s, and there is no `.animation` on rows.
- [ ] A value change rolls or morphs, with no bounce. Loading → content cross-fades in the same box.
- [ ] Scrolling and overscrolling while something animates: nothing lags.
- [ ] Durations at most 0.35 s for feedback, ease out for responses, ease in for accelerating reveals.
- [ ] Reduce Motion: no slides, keyframes or particles.

**Performance**
- [ ] No per-frame CPU drawing and no state rewritten every frame. Motion is CA (transitions, keyframes, counters).
- [ ] One CA commit per frame. Hosted natives only where real playback or input needs them; many small glass shapes baked.
- [ ] A redesign or move carries numbers from the first build: no main-thread block over 8 ms, open in the same pass, memory within budget (START_HERE §8).

### 8. Good vs bad pictures

Rendered with `loom shot` from the documents in img/src. Rerender from the repository root with `tools/loom/loom shot docs/loom/design/img/src/<name>.loom --repo . docs/loom/design/img/<name>.png` (add `--dark` for `badge-dark.png`).

**Badges.** The light baked glass (left) draws a white rim and a shadow, which reads as a doubled ring. Use dark baked glass at 0.96 with no shadow and digits 0.5 pt up (right).


**Inset.** `.padding` on a search field puts the inset inside its background, so the field fills the width and grows 20 pt taller. `.margin` insets it.


**Chrome colour.** Back and Edit in the accent compete with the content. In the text colour they recede.


**Empty state.** The bad one has a card, a bold 19 pt left title, a paragraph, a red sentence and two rectangular buttons. The good one has a centred illustration, a 15 pt title, one line and one pill.


**Settings.** The bad one has a bold title, nested boxes, hex blue and green, mixed radii and a framed card. The good one has `Header`, `Card`, `SwitchRow`, a row with a value, and `Footer`.


**Full-bleed media.** The bad one boxes the map in, with an opaque bar, a divider and a rectangular button. The good one lets the map fill the window, with the venue pill and the primary action floating as glass.


Not drawn, described instead:
- **Stretched icon:** a 17 pt compose icon masked onto a 30 pt `Rect` fills the whole button as a blurry blob. The fixed version keeps 17 pt, centred.
- **Lagging banner:** during overscroll a banner with `.animation(0.32)` stays behind for about a third of a second while the rows below have already moved.
- **Slow reveal:** 12 rows at 0.7 s with a linear pen feel like a typewriter. At 0.4 s with `easeIn` the list snaps into place.
- **Chat skeleton:** it slid in from the left, faded in, and showed outgoing bubbles. The centred spinner is better than a skeleton that is wrong.

### 9. Notices, alerts, menus and tooltips come from the document

A library never decides what a notice says or draws UI over the window. It runs the side effect and returns a result; the document shows the toast, the check, the question, the menu or the tooltip with the `ui` library. `tools/lint-swift-ui` counts the Swift helpers that are left (`ContextMenu(`, `AppMenu.show`, `tooltip(for:)`) and fails when a file's count grows. The toast and alert helpers (`showModalText`, `showModalSuccess`, `showSuccess`, `alert(for:)`, `verifyAlert`, `verifyAlert_button`) are deleted; their ceiling is 0, no baseline can raise it, and the lint fails on any use of those names. Copy-ready blocks: snippets 17 to 21.

### 9.1 Toast
`ui.toast(text, title?, options?)` shows `alerts.toast`, a Loom glass pill drawn exactly like the deleted `showModalText`. The text reads `**bold**` and `label`; the reading time is 5 to 10 s by length. A new toast replaces the one on screen. `options`: `button` and `event` for a trailing action such as Undo (`on <event>()`); `tap` for a click on the toast body, and on its links when there is no `link` (`on <tap>()`, the shared media's "Downloaded. Show in Finder"); `link` for link clicks (`on <link>(url)`); `value`, passed to the `event` and `tap` handlers (`on <tap>(value)`); `seconds`. The library function that used to call `showModalText` disappears: the document calls `ui.toast(l10n(...))` after the `await` that did the work.

### 9.2 Success
`ui.success(seconds?)` shows the success check (`alerts.toast` in its success kind). Use it only where the change has no other visible result; a row that updates in place needs no check (§1.3).

### 9.3 Tooltip
`ui.tooltip(anchorId, text, options?)` points the app tooltip at an element of the calling document. Give the anchor an `.id`. The tooltip is the `app.tooltip` document (InputDataUI): a bubble and its arrow drawn as one glass shape (`.glass` on a `Path`, the toast's recipe: `tint: "background"`, `tintAlpha: 0.9`, the day rim and shadow), 13 pt medium text in `text`, links and the button in the accent. It fades in and slides 5 pt into place in 0.2 s (no slide with Reduce Motion), the arrow follows the anchor and stays clear of the corners, and a new tooltip in the same window moves the one on screen. `options`:
- `button` and `event`: a trailing button that runs `on <event>()`;
- `seconds` (0.5 to 30, default 3) and `width` (40 to 600 pt, default 350);
- `alignment`: `"left"` (natural) or `"right"` (trailing) aligns the text inside the bubble; it is centred by default;
- `rect: ["x", "y", "width", "height"]`: point at a part of the element, in its own coordinates with the origin at the top left;
- `link`: the text reads `**bold**` and `label`, and a click on a link runs `on <link>(url)`.

A tooltip after a tap that also changes layout waits for it: `after(0.2) { ui.tooltip(anchor, text) }`. A hover hint calls it from `.onHover { if hovering && ... { ui.tooltip(...) } }`, as the send cluster does for Done and the record mode. The hover help tag is the `.tooltip(text)` modifier, not this. Native views without a document (chat rows, the recorder overlay, the slow mode timer that updates its text) show the same document through `AnchoredTooltip.show(for:text:...)` in LoomNative: it passes raw text, an `NSAttributedString` (read as text, bold and links only) or markdown, and `LoomAnchoredTooltip` in InputDataUI places it. `tooltip(for:)` and the Swift bubble are deleted; the lint keeps them at 0.

### 9.4 Confirmation and alert with an async result
`await ui.confirm(title, text, button?, destructive?, cancel?)` resolves to true or false; `await ui.confirmOption(text, button, option, title?, checked?)` to the checkbox state or nil; `await ui.ask(spec)` covers the rest of `verifyAlert` (markdown text, `third` button, `option` and `checked`, `destructive`, `single` for an OK-only alert, `avatar` for a peer header, `avatars: [from, to]` for the two-avatar handover header, `disclaimer` for the grey fine print under the text) and resolves to `["button": "ok"|"third"|"cancel", "ok": bool, "checked": bool, "dismissed": bool]`. `"cancel"` is the Cancel button or no button at all; `dismissed` is true only when the alert closed without a button (Esc, a click outside, the window closing), so analytics can tell the two apart. Swift sites that no document owns use the same alert through `LoomAppUI.ask` and `LoomAppUI.info` (`answer.dismissed`, `disclaimer:`, `transfer:` for the ownership handover, `header:` for any other `ModalAlertData.Header`), or `LoomAppUI.confirmed` for a `Signal<Bool>` inside a signal chain. Every one opens over the calling screen's window. The library keeps a plain action that takes the answer as an argument (`developer.addAccount(testing)`), so the question, its strings and the branching live in the document.

Text someone else wrote (a web page's `alert`/`confirm`, a bot name or a page-supplied reason, a site's domain) goes in with `plain: true`: `text` and `title` are shown exactly as given, never read as markdown, with bidi overrides and control characters removed and the length cut. To keep a translation's bold around such a name, pass `text` as runs (`[["text": name, "bold": true], " wants your location"]`); in Swift, `LoomAppUI.ask(plain: attributed)` turns a `MarkdownTemplateValues` rendering into those runs. Code with no document behind it (hooks, native views, flows that outlive their screen) uses the same alert through `LoomAppUI.ask`, `info`, `toast` and `success` in AlertsUI, never the legacy helpers.

### 9.5 Menu
`ui.menu(event, items)` from `.onMenu`, a `tapOnPress` row or a bar button. Records take `title`, `id`, `icon` (menu animation), `destructive`, `checked`, `enabled`, `key`, `spans` (custom emoji titles), `wrap`, `items` (submenu), `separator`, `hover`, `avatar` with `status`, `ring` and `lock` (peer rows), `image`, `badge`, and now `header: true` (a grey row that can't be picked), `media: ["source": s, "width": w, "height": h]` (a custom row drawn by a `Media` source) and `strip: [["media": s, "id": x, "label": l, "size": 26], ...]` (a row of tappable tiles, such as reactions or emoji; a tile pick runs `on <event>(id)` like an item). Build the records in the document from raw data; the library only performs the picked action.

`let picked = await ui.menu(items)` is the same menu without an event: it resolves to the picked item's `id`, or nil when the menu closes without a pick. Use it where the document can't declare a named handler (the `chat.header.*` documents) or where the branch is short and local:
```
.onMenu {
    let picked = await ui.menu(pinnedMenuItems())
    if picked == "hide" { chatHeader.hidePinned(ns) }
}
```
Keep the items in a pure `func` of the module so `.onTap`, `.onMenu` and `.onLongPress` share them, and give the library one plain action per item. Menus whose lifetime matters to Swift stay there: an analytics presentation that spans the open menu, a reaction strip window attached to it, disabled info rows with a fixed width, key equivalents. In a test, mock the pick with `library("ui.menu", ["value": "hide"])` in the `.mock.loom` scenario, `advance(25)` after `tap`/`menu`, and `expectCall("ui.menu", args: [items])`.

### Sources

- Owner decisions: the design notes of 2026-12-14/15 (accepted and rejected designs), the mockup, perf-gate and verify-with-shot feedback, and the motion notes (download morph, menu bubble, dictation effects).
- Commits on beta, 2026-12-14/15: 1fb41348de (counter without bump), 5260e348f6 (banner animation removed), c6e648b5e7 (stretched icon), 989bbde572 (optical digits), 1e24f3bdf8 (dark baked glass), ba4123eca9 (0.1 s exit fade), 0a702c7e2c (no intro replay, no avatars through the skeleton), 6bce6d6e72 (bot keyboard back to original), 8cfb4358b4 and 02675a2c6d (chat skeleton slid in, then turned off), f311c052b4 (location preview), 31c467c284 (text-only button), 181a4d70fc (text-colour headers), 63966c15ec (faster accelerating reveal).

## Snippets: copy-ready recipes

Copy-ready recipes for the rules in guidelines.md. Every block compiles with the Telegram prelude. After editing this file (or the code in guidelines.md), recheck every block from the repository root:

```sh
d=$(mktemp -d); for f in snippets guidelines; do awk -v d="$d" -v f="$f" '/^```loom$/{n++; o=sprintf("%s/%s%02d.loom", d, f, n); w=1; next} /^```$/{w=0} w{print > o}' docs/loom/design/$f.md; done; tools/loom/loom check "$d" --repo .
```

Snippets use plain text for brevity. Real screens use `l10n("Key")` for every visible string and give everything a test or the user taps an `.id`. Icon names are real `icon.*` names. Each snippet is a whole document, so you can paste it into a scratch `.loom` and run `tools/loom/loom shot <file> --repo . out.png`.

| # | Need | Snippet |
|---|---|---|
| 1 | A settings page | Settings section |
| 2 | An explanation modal | Info sheet |
| 3 | Nothing to show yet | Empty state |
| 4 | Loading, empty and results in one place | Inline states that keep their size |
| 5 | An unread or count badge | Glass badge with a rolling counter |
| 6 | Rows that come and go | List insert and remove |
| 7 | Controls over a map, photo or video | Floating glass controls over full-bleed content |
| 8 | A header with actions | Header with text-colour buttons |
| 9 | A pushed page with back and an action | Navigation bar |
| 10 | Numbers and labels that change | Changing numbers and labels |
| 11 | A section that opens | Expand and collapse |
| 12 | Tabs that switch a pane | Pane switch toward the chosen tab |
| 13 | A placeholder while loading | Skeleton that hands over to content |
| 14 | A card that appears once | Entrance with Reduce Motion |
| 15 | A button that waits for a write | Loading in a button |
| 17 | Tell what happened, with Undo | Toast |
| 18 | Confirm a change that shows nothing else | Success |
| 19 | Point at an element | Tooltip at an element |
| 20 | Ask before acting | Confirmation with an async result |
| 21 | A context menu with rich rows | Menu with a reaction strip |

### 1. Settings section

Header, card, rows and footer from the prelude. Icons come first and move the separator to 34. The value never wraps. A destructive action gets its own card at the end.

```loom
state notify = true
state sound = "Note"
on toggle(id) { if id == "notify" { notify = !notify } }
Screen {
    SectionGap()
    Header(text: "Notifications")
    Card {
        SwitchRow(title: "Show notifications", on: notify, id: "notify")
        RowSeparator()
        Row(id: "sound") { RowTitle(text: "Sound"); Spacer(); RowValue(text: sound).lineLimit(1).padding(leading: 16); RowNext() }
    }
    Footer(text: "Applies to new messages.")
    SectionGap()
    Card {
        Row(id: "privacy") { RowIcon(name: "icon.settingsPrivacy"); RowTitle(text: "Privacy and Security"); Spacer(); RowNext() }
        RowSeparator(inset: 34)
        Row(id: "data") { RowIcon(name: "icon.settingsStorage"); RowTitle(text: "Data and Storage"); Spacer(); RowValue(text: "1.2 GB"); RowNext() }
    }
    SectionGap()
    Card { ActionRow(title: "Delete All Chats", id: "deleteAll", color: "red") }
}
```

### 2. Info sheet

A modal that explains one thing. The host draws the header, close button and primary pill (`meta button`). There are no cards, so the whole sheet is `card` coloured. One hero, a two-line title, at most three option lines, and nothing else.

```loom
meta presentation = "modal"
meta button = "Monetization.Intro.Understood"
meta width = 340
meta background = "card"
meta modalBackground = "card"
import ui
on primary() { ui.done() }
FillScreen(bottom: 30) {
    SectionGap()
    VStack(spacing: 20, alignment: .center) {
        Media("frames:app.duck_empty:once").frame(width: 100, height: 100).accessibility(role: "none")
        Text {
            Span("Gift Auctions")
            Span("\n")
            Span("Bid for limited gifts in rounds.").font(size: 13, weight: .regular).color(.secondary)
        }.font(.title).color(.text).textAlign(.center)
        OptionsList(options: [
            ["image": "icon.auctionTopBidders", "title": "Top bidders win", "text": "The highest bids at the end of a round get the gifts."],
            ["image": "icon.auctionBidCarryover", "title": "Bids carry over", "text": "A bid that loses moves to the next round."],
            ["image": "icon.auctionMissedBidders", "title": "Refunds", "text": "Stars come back if you never win."]
        ])
    }.padding(h: pageInset).fillWidth().pixelCenter("round")
}.background(.card)
```

### 3. Empty state

Centred on the page background, never in a card: the duck (or a feature sticker) at 120, a title of a few words, one line of help, and at most one action. The minimum height keeps the page from jumping when content arrives.

```loom
state items = []
FillScreen(bottom: 0) {
    VStack(spacing: 0, alignment: .center) {
        Spacer()
        Media("frames:app.duck_empty:once").frame(width: 120, height: 120).accessibility(role: "none")
        Text("No saved replies").font(size: 15, weight: .medium).color(.text).textAlign(.center).margin(top: 14)
        Text("Save a message to reuse it in any chat.").font(.body).color(.secondary).textAlign(.center).frame(maxWidth: 300).margin(top: 6)
        HStack(spacing: 0) {
            Text("Add Reply").font(size: 13, weight: .medium).color(.accentText).lineLimit(1)
        }.padding(h: 18).frame(height: 36).glass(radius: 18, tint: .accent, tintAlpha: 0.88, interactive: true)
            .margin(top: 18).id("add").accessibility("Add Reply", role: "button").onTap { emit("add") }
        Spacer()
        Spacer()
    }.padding(h: 40).frame(minHeight: 320).fillWidth()
}
```

### 4. Inline states that keep their size

Loading, empty and results share one fixed box, so the modal never resizes. A state change cross-fades quickly; the spinner is the plain one, not a skeleton.

```loom
state query = ""
state loading = false
state items = [["id": 1, "title": "Design"], ["id": 2, "title": "Backend"]]
func shown() = filter(items, x => query == "" || contains(lower(x.title), lower(query)))
VStack(spacing: 0) {
    SearchField("Search", text: $query).margin(h: pageInset, v: 10)
    ZStack(alignment: .topLeading) {
        if loading {
            VStack(spacing: 0, alignment: .center) { Spacer(); Spinner().frame(width: 28, height: 28); Spacer() }
                .fillWidth().fillHeight().transition("fade/0.2|fade/0.12").id("loading")
        } else if count(shown()) == 0 {
            VStack(spacing: 0, alignment: .center) {
                Spacer()
                Media("frames:app.duck_empty:once").frame(width: 100, height: 100).accessibility(role: "none")
                Text("Nothing found").font(size: 15, weight: .medium).color(.text).margin(top: 12)
                Text("Try another word.").font(.body).color(.secondary).margin(top: 6)
                Spacer()
            }.fillWidth().fillHeight().transition("fade/0.2|fade/0.12").id("empty")
        } else {
            ScrollView {
                List(spacing: 0) {
                    for it, i in shown() key it.id {
                        VStack(spacing: 0) {
                            if i > 0 { RowSeparator() }
                            LinkRow(title: it.title, id: "\(it.id)")
                        }
                    }
                }.background(.card).cornerRadius(cardCornerRadius).clip().margin(h: pageInset)
            }.fillWidth().fillHeight().transition("fade/0.2|fade/0.12").id("results")
        }
    }.frame(height: 300).fillWidth()
}.fillWidth().background(.background)
```

### 5. Glass badge with a rolling counter

The badge recipe used by the chat list, tab bar, folders and the scroll-down button. Baked dark glass in both themes (`tintAlpha` 0.96, no shadow), digits half a point up for optical centring, `.counter()` for changes, a soft spring when it appears. No scale bump when the number changes. The `.animation` on the badge only widens it smoothly from 9 to 10; it is a leaf, not a list row.

```loom
state unread = 3
component CountBadge(text, fill = "accent", ink = "accentText") {
    HStack(spacing: 0) {
        Text(text).font(size: 11, weight: .medium).color(ink).lineLimit(1).padding(h: 5).offsetY(-0.5).counter()
    }.justify(.center).pixelCenter("round").frame(minWidth: 20, height: 20).cornerRadius(10)
        .glass(radius: 10, tint: fill, tintAlpha: 0.96, appearance: "dark", border: true, shadow: false, interactive: false, look: "baked")
        .animation(duration: 0.25, curve: "easeOut").accessibility(role: "none")
}
Screen {
    SectionGap()
    Card {
        Row(id: "chats") {
            RowTitle(text: "Chats")
            Spacer()
            if unread > 0 { CountBadge(text: unread > 99 ? "99+" : str(unread)).transition("softGrow@0.4/0.4/spring|softShrink@0.4/0.18/easeIn").id("badge") }
        }
    }
    HStack(spacing: 16) {
        TextButton(title: "Add one").onTap { unread += 1 }.id("more")
        TextButton(title: "Mark as read").onTap { unread = 0 }.id("read")
    }.padding(leading: headerInset, top: 12)
}
```

### 6. List insert and remove

Rows enter with a short fade and leave with a 0.1 s fade, so the rows sliding into the gap never draw over the leaving one. The timing comes from the update (`withAnimation` here; app hosts animate their own updates structurally). There is no `.animation` on the row: it would follow every frame change the list makes and lag behind the scroll.

```loom
state items = [["id": 1, "title": "Design"], ["id": 2, "title": "Backend"], ["id": 3, "title": "Support"]]
state next = 4
on open(id) { withAnimation(0.25) { items = filter(items, x => "\(x.id)" != id) } }
VStack(spacing: 0) {
    ScrollView {
        List(spacing: 0) {
            for it, i in items key it.id {
                VStack(spacing: 0) {
                    if i > 0 { RowSeparator() }
                    Row(id: "\(it.id)") { RowTitle(text: it.title); Spacer(); RowNext() }
                }.transition("fade/0.2/easeOut|fade/0.1/easeOut")
            }
        }.background(.card).cornerRadius(cardCornerRadius).clip().margin(h: pageInset, top: 20)
    }.grow()
    ModalWideButton(title: "Add Team", color: "accentText").glass(radius: 999, tint: .accent, interactive: true).margin(h: pageInset, top: 8, bottom: 20)
        .onTap { withAnimation(0.25) { items = [["id": next, "title": "Team \(next)"]] + items; next += 1 } }.id("add")
}.fillWidth().fillHeight().background(.background)
```

### 7. Floating glass controls over full-bleed content

The location preview pattern: the content fills the whole window and the controls float over it as glass, clear of the edges. The `Wallpaper` stands in for the map `Media`. `.aboveNatives()` keeps the controls above a hosted native view.

```loom
import ui
ZStack(alignment: .topLeading) {
    Wallpaper(colors: ["#7FA381", "#FFF5C5", "#336F55", "#FBE37D"]).fillWidth().fillHeight().id("content")
    VStack(spacing: 0) {
        HStack(spacing: 10, alignment: .center) {
            GlassButton(image: "icon.modalClose").onTap { ui.done() }.id("close").accessibility("Close", role: "button")
            Spacer()
            VStack(spacing: 1, alignment: .center) {
                Text("Cafe Pushkin").font(size: 13, weight: .semibold).color(.text).lineLimit(1)
                Text("Tverskoy Blvd, 26A").font(size: 11).color(.secondary).lineLimit(1)
            }.padding(h: 16).frame(height: 40).glass(radius: 20, interactive: true).frame(maxWidth: 260).id("venue")
            Spacer()
            GlassButton(image: "icon.locationMapLocate").id("locate").accessibility("Locate", role: "button")
        }.padding(h: 14, top: 14)
        Spacer()
        HStack(spacing: 0) {
            Text("Open in Maps").font(size: 14, weight: .semibold).color(.accentText).lineLimit(1)
        }.padding(h: 22).frame(height: 44).justify(.center).glass(radius: 22, tint: .accent, tintAlpha: 0.85, interactive: true)
            .alignSelf(.center).margin(bottom: 44).id("open").accessibility("Open in Maps", role: "button").onTap { emit("open") }
    }.fillWidth().fillHeight().aboveNatives()
}.fillWidth().fillHeight()
```

### 8. Header with text-colour buttons

Header actions (compose, edit, options, back) use the text colour, not the accent. A template icon is tinted through a mask on a box that keeps the image's own size: the invisible `Image` sizes the box, the background fills it and the mask cuts the icon out. Never mask a `Rect().fillWidth().fillHeight()`: it stretches the icon to the button.

```loom
component HeaderIcon(image, label, id) {
    Button {
        ZStack { Image(image).opacity(0) }.background(.text).mask(image: image).accessibility(role: "none")
    }.frame(width: 30, height: 30).justify(.center).pressOpacity(1).pressScale(1.03).id(id).accessibility(label, role: "button")
}
VStack(spacing: 0) {
    ZStack(alignment: .topLeading) {
        VStack(spacing: 0, alignment: .center) { Text("Chats").font(size: 14, weight: .medium).color(.text).lineLimit(1) }.pixelCenter("round").frame(height: 50).fillWidth()
        HStack(spacing: 4, alignment: .center) {
            TextButton(title: "Edit", size: 14, color: "text", padH: 8, height: 30, scale: 1.03).id("edit")
            Spacer()
            HeaderIcon(image: "icon.composeNewChat", label: "New Message", id: "compose")
        }.padding(h: 10).frame(height: 50).fillWidth()
    }.frame(height: 50).fillWidth()
    Spacer()
}.fillWidth().fillHeight().background(.card)
```

### 9. Navigation bar

A pushed page: glass back and a glass text action in the text colour, a centred 14 pt title, and the content scrolling under a fade instead of a filled bar.

```loom
ZStack(alignment: .topLeading) {
    Screen {
        Spacer().frame(height: 64)
        Card {
            LinkRow(title: "All Chats", id: "all")
            RowSeparator()
            LinkRow(title: "Unread", id: "unread")
        }
        Footer(text: "Drag folders to reorder them.")
    }
    NavigationBar(title: "Folders", back: true) {
        Spacer()
        BarTextButton(title: "Edit").onTap { emit("edit") }.id("edit")
    }
}.fillWidth().fillHeight()
```

### 10. Changing numbers and labels

Digits roll with `.counter()` (tabular, only the changed digits move). A word that changes morphs with `textMorph`. Neither scales or bounces.

```loom
state balance = 1250
state following = false
Screen {
    SectionGap()
    Card {
        Row(id: "balance") {
            RowTitle(text: "Balance")
            Spacer()
            Text("\(balance)").font(.row).color(.secondary).monospaced("digits").lineLimit(1).counter()
        }
        RowSeparator()
        Row(id: "follow") {
            RowTitle(text: "Channel")
            Spacer()
            Text(following ? "Following" : "Follow").font(.row).color(following ? "secondary" : "accent").lineLimit(1).contentTransition("textMorph")
        }
    }
    HStack(spacing: 16) {
        TextButton(title: "Top up").onTap { balance += 250 }.id("topUp")
        TextButton(title: "Follow").onTap { following = !following }.id("toggle")
    }.padding(leading: headerInset, top: 12)
}
```

### 11. Expand and collapse

The card clips and animates its own height; the new rows fade in; the chevron turns. 0.25 s, ease out.

```loom
state open = false
state lines = [["id": 1, "title": "Keyboard"], ["id": 2, "title": "Cable"]]
Screen {
    SectionGap()
    Card {
        Row(id: "toggle") {
            RowTitle(text: "Items")
            Spacer()
            Image("next").rotation(open ? 90 : 0).animation(duration: 0.25, curve: "easeOut")
        }.onTap { withAnimation(0.25) { open = !open } }
        if open {
            VStack(spacing: 0) {
                for line in slice(lines, 0, 50) key line.id {
                    RowSeparator()
                    Row(id: "line-\(line.id)") { RowTitle(text: line.title, color: "secondary"); Spacer() }
                }
            }.transition(.fade).id("rows")
        }
    }.clip().animation(duration: 0.25, curve: "easeOut")
}
```

### 12. Pane switch toward the chosen tab

The share modal pattern: re-key one pane by the selected tab and slide it toward the side of the chosen tab, inside a clipped container. Reduce Motion gets a cross-fade.

```loom
import motion
state reduced = false from motion.reduced()
state tab = 0
state forward = true
func paneTransition() = reduced ? "fade/0.2|fade/0.12" : forward ? "slideRightFade/0.3/spring|slideLeftFade/0.3/spring" : "slideLeftFade/0.3/spring|slideRightFade/0.3/spring"
on select(id, index) {
    forward = index >= tab
    withAnimation(0.3) { tab = index }
}
VStack(spacing: 0) {
    SegmentBar(titles: ["All", "Unread", "Groups"], selected: tab, width: 300, id: "tabs").alignSelf(.center).margin(v: 10)
    ZStack(alignment: .topLeading) {
        for pane in [tab] key pane {
            Screen {
                SectionGap()
                Card {
                    for i in range(4) key i {
                        if i > 0 { RowSeparator() }
                        LinkRow(title: "Chat \(pane * 10 + i)", id: "chat-\(pane)-\(i)")
                    }
                }
            }.fillWidth().fillHeight().transition(paneTransition())
        }
    }.fillWidth().grow().clip()
}.fillWidth().fillHeight().background(.background)
```

### 13. Skeleton that hands over to content

Use a skeleton only where it has the shape of the real content and the wait is visible (chat list, search, news channels). It appears at once, with no fade in, and leaves with a short fade while the content comes in. For a chat history or a short wait, use the centred spinner.

```loom
state rows = []
state loaded = false
component SkeletonRow(i) {
    HStack(spacing: 10, alignment: .center) {
        ShimmerBlock(radius: 18).frame(width: 36, height: 36)
        VStack(spacing: 8, alignment: .leading) {
            ShimmerBlock(radius: 4).frame(width: 120 + (i % 3) * 30, height: 10)
            ShimmerBlock(radius: 4).frame(width: 180 - (i % 2) * 40, height: 8)
        }
        Spacer()
    }.padding(h: rowInset).frame(height: 50).fillWidth()
}
Screen {
    SectionGap()
    Card(trailing: 0) {
        if !loaded {
            VStack(spacing: 0) { for i in range(5) key i { SkeletonRow(i: i) } }.transition("|fade/0.15/easeOut").id("skeleton")
        } else {
            VStack(spacing: 0) {
                for r, i in slice(rows, 0, 50) key r.id {
                    if i > 0 { RowSeparator(inset: 46) }
                    PeerRow(id: r.id, avatar: r.id, title: r.title, status: r.status)
                }
            }.transition("fade/0.2/easeOut|").id("rows")
        }
    }
}
```

### 14. Entrance with Reduce Motion

A card that appears once over the chat wallpaper (an empty chat) settles in 0.3 s with ease out: a small rise and scale, not a bounce. With Reduce Motion it is simply there. It is glass because it floats over the wallpaper; on a plain page it would be an opaque card. The `Wallpaper` stands in for the chat background.

```loom
import motion
state reduced = false from motion.reduced()
ZStack(alignment: .topLeading) {
    Wallpaper(colors: ["#DBDDBB", "#6BA587", "#D5D88D", "#88B884"]).fillWidth().fillHeight()
    VStack(spacing: 0, alignment: .center) {
        Spacer()
        VStack(spacing: 0, alignment: .center) {
            Text("No messages here yet").font(size: 15, weight: .medium).color(.text).textAlign(.center)
            Text("Send a message or tap the greeting below.").font(.body).color("text@0.7").textAlign(.center).margin(top: 6)
        }.padding(h: 20, v: 18).frame(width: 260)
            .glass(radius: 24, tint: .card, tintAlpha: 0.62, shadow: true, border: true)
            .keyframes(opacity: reduced ? [] : [0, 1], scale: reduced ? [] : [0.96, 1], y: reduced ? [] : [8, 0], duration: 0.3, curve: "easeOut")
            .id("card")
        Spacer()
    }.fillWidth().fillHeight()
}.fillWidth().fillHeight()
```

### 15. Loading in a button

A write started by a button spins in that button: the modal's own button through `meta buttonState`, a glass pill through `TextButton(loading:)`, a small custom pill through `ButtonLoading`. Taps stop at once; the title gives way to the `InfiniteProgress` arc after 0.25 s, so a quick call never flashes. A failure gives the title back and shows the old alert. A page's Done button takes the same `"loading"` key in its `meta doneState` record. `time.sleep` stands in for the library function.

```loom
meta presentation = "modal"
meta button = "Save"
meta buttonState = "button"
meta closeButton = true
import time
import ui

state saving = false
state button = ["loading": false]
state adding = false

on primary() {
    if !saving {
        saving = true
        button = ["loading": true]
        try {
            await time.sleep(1200)
            ui.toast("Saved")
            ui.done()
        } catch err {
            if err != "cancelled" {
                saving = false
                button = ["loading": false]
                ui.info("Couldn't save. Try again later.")
            }
        }
    }
}

on add() {
    if !adding {
        adding = true
        try { await time.sleep(800) } catch err { }
        adding = false
    }
}

VStack(spacing: 20, alignment: .center) {
    TextButton(title: "Add Members", weight: "medium", color: "accentText", height: 40, scale: 1.03, loading: adding)
        .fillWidth().glass(radius: 20, tint: "accent").id("addMembers").onTap { emit("add") }
    Button {
        ButtonLoading(loading: adding, color: "accentText", size: 12) {
            Text("ADD").font(size: 13, weight: .medium).color(.accentText)
        }
    }.padding(h: 7, v: 4).background(.accent).cornerRadius(5).disabled(adding).id("addPack").onTap { emit("add") }
}.padding(h: 20, v: 20).fillWidth()
```

### 16. Waiting in a row, a switch and a menu's row

A write started from a row, a switch or a menu waits in that row (guidelines 2.11). Keep the id of the waiting row in one state slot: kit rows take `"pending"`, a custom row wraps its accessory in `RowTrailing(pending:)` and adds `.busy`. The row keeps its look but takes no input, the accessory gives way to `RowSpinner()` after 0.25 s, and VoiceOver hears "Loading". The switch flips at once and flips back on failure; the menu closes at once and its row waits. `time.sleep` stands in for the library function.

```loom
import time
import ui

state busy = ""
state shownFilter = nil
state savedFilter = false
state ttl = 7

on open(id) {
    if (id == "clear" || id == "custom") && busy == "" {
        busy = id
        try {
            await time.sleep(1200)
        } catch err {
            if err != "cancelled" { ui.info("Couldn't delete. Try again later.") }
        }
        busy = ""
    }
}

on toggle(id) {
    if id == "filter" && busy == "" {
        let next = !(shownFilter ?? savedFilter)
        shownFilter = next
        busy = "filter"
        try {
            await time.sleep(800)
            savedFilter = next
        } catch err {
            shownFilter = nil
            if err != "cancelled" { ui.info("Couldn't save. Try again later.") }
        }
        busy = ""
    }
}

on select(id) {
    if id == "ttl" && busy == "" {
        ui.menu("ttlPicked", [["title": "1 week", "id": 7], ["title": "1 month", "id": 30]])
    }
}

on ttlPicked(days) {
    if busy == "" {
        busy = "ttl"
        try {
            await time.sleep(800)
            ttl = days
        } catch err {
            if err != "cancelled" { ui.info("Couldn't save. Try again later.") }
        }
        busy = ""
    }
}

SettingsPage(sections: [
    ["rows": [
        ["kind": "action", "id": "clear", "title": "Delete All Cloud Drafts", "color": "text", "pending": busy == "clear"],
        ["kind": "switch", "id": "filter", "title": "Filter Spam", "on": shownFilter ?? savedFilter, "pending": busy == "filter"],
        ["kind": "selector", "id": "ttl", "title": "If Inactive For", "value": ttl == 7 ? "1 week" : "1 month", "pending": busy == "ttl"]
    ]],
    ["id": "custom"]
]) {
    slot section(s) {
        Card {
            Row(id: "custom") {
                RowTitle(text: "Custom Row")
                Spacer()
                RowTrailing(pending: busy == "custom") { RowValue(text: "On"); RowNext() }
            }.busy(busy == "custom").onTap { emit("open", "custom") }
        }
    }
}
```

### 17. Toast

The library only does the work; the document says what happened. Before, `createBot.successNotice(title, text)` called `showModalText` in Swift; now the Swift function is gone:

```loom
import ui

state name = "Workshop Helper"
state archived = false

on undo() { archived = false }

func archive() {
    archived = true
    ui.toast("**\(name)** moved to the archive.", nil, ["button": "Undo", "event": "undo"])
}

Screen {
    Card { Row(id: "archive") { RowTitle(text: "Archive"); Spacer() }.onTap { archive() } }
}
```

### 18. Success

```loom
import ui

func saved() { ui.success(1) }

Screen {
    Card { Row(id: "save") { RowTitle(text: "Save Changes"); Spacer() }.onTap { saved() } }
}
```

### 19. Tooltip at an element

```loom
import ui

state mode = "translate"

func pickStyle() {
    mode = "style"
    after(0.2) { ui.tooltip("style.formal", "Select a style") }
}

Screen {
    Card {
        Row(id: "tab_style") { RowTitle(text: "Style"); Spacer() }.onTap { pickStyle() }
        Row(id: "style.formal") { RowTitle(text: "Formal"); Spacer() }
    }
}
```

### 20. Confirmation with an async result

The question and its branching live in the document; the library keeps a plain action that takes the answer (`developer.addAccount(testing)` replaced a Swift `verifyAlert(option:)`):

```loom
import ui

state log = ""

func addAccount() {
    let testing = await ui.confirmOption("", "Add", "Test Environment", "Add Account", false)
    if testing != nil { log = testing ? "test" : "production" }
}

func deleteChat() {
    let answer = await ui.ask(["title": "Delete Chat", "text": "Delete the chat with **Casey**?", "ok": "Delete", "destructive": true, "third": "Delete for Both"])
    if answer.ok { log = answer.button }
}

Screen {
    Card {
        Row(id: "add") { RowTitle(text: "Add Account"); Spacer() }.onTap { addAccount() }
        Row(id: "delete") { RowTitle(text: "Delete Chat").color(.red); Spacer() }.onTap { deleteChat() }
    }
}
```

### 21. Menu with a reaction strip

```loom
import ui

state reaction = ""

on picked(id) {
    if startsWith(id, "react.") { reaction = id } else if id == "copy" { ui.copy("Hello", "Copied") }
}

func openMenu() {
    ui.menu("picked", [
        ["title": "Reactions", "strip": [["media": "frames:menu.menu_reactions:still:tint", "id": "react.like", "label": "Like"]]],
        ["separator": true],
        ["title": "Message", "header": true],
        ["title": "Copy", "id": "copy", "icon": "menu_copy", "key": "⌘C"],
        ["title": "Delete", "id": "delete", "icon": "menu_delete", "destructive": true]
    ])
}

Screen {
    Card { Row(id: "bubble") { RowTitle(text: "Hello"); Spacer() }.onMenu { openMenu() } }
}
```
