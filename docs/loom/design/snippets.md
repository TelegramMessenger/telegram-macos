# Design snippets

Copy-ready recipes for the rules in [guidelines.md](guidelines.md). Every block compiles with the Telegram prelude. After editing this file (or the code in guidelines.md), recheck every block from the repository root:

```sh
d=$(mktemp -d); for f in snippets guidelines; do awk -v d="$d" -v f="$f" '/^```loom$/{n++; o=sprintf("%s/%s%02d.loom", d, f, n); w=1; next} /^```$/{w=0} w{print > o}' docs/loom/design/$f.md; done; tools/loom/loom check "$d" --repo .
```

Snippets use plain text for brevity. Real screens use `l10n("Key")` for every visible string and give everything a test or the user taps an `.id`. Icon names are real `icon.*` names. Each snippet is a whole document, so you can paste it into a scratch `.loom` and run `tools/loom/loom shot <file> --repo . out.png`.

| # | Need | Snippet |
|---|---|---|
| 1 | A settings page | [Settings section](#1-settings-section) |
| 2 | An explanation modal | [Info sheet](#2-info-sheet) |
| 3 | Nothing to show yet | [Empty state](#3-empty-state) |
| 4 | Loading, empty and results in one place | [Inline states that keep their size](#4-inline-states-that-keep-their-size) |
| 5 | An unread or count badge | [Glass badge with a rolling counter](#5-glass-badge-with-a-rolling-counter) |
| 6 | Rows that come and go | [List insert and remove](#6-list-insert-and-remove) |
| 7 | Controls over a map, photo or video | [Floating glass controls over full-bleed content](#7-floating-glass-controls-over-full-bleed-content) |
| 8 | A header with actions | [Header with text-colour buttons](#8-header-with-text-colour-buttons) |
| 9 | A pushed page with back and an action | [Navigation bar](#9-navigation-bar) |
| 10 | Numbers and labels that change | [Changing numbers and labels](#10-changing-numbers-and-labels) |
| 11 | A section that opens | [Expand and collapse](#11-expand-and-collapse) |
| 12 | Tabs that switch a pane | [Pane switch toward the chosen tab](#12-pane-switch-toward-the-chosen-tab) |
| 13 | A placeholder while loading | [Skeleton that hands over to content](#13-skeleton-that-hands-over-to-content) |
| 14 | A card that appears once | [Entrance with Reduce Motion](#14-entrance-with-reduce-motion) |
| 15 | A button that waits for a write | [Loading in a button](#15-loading-in-a-button) |
| 17 | Tell what happened, with Undo | [Toast](#17-toast) |
| 18 | Confirm a change that shows nothing else | [Success](#18-success) |
| 19 | Point at an element | [Tooltip at an element](#19-tooltip-at-an-element) |
| 20 | Ask before acting | [Confirmation with an async result](#20-confirmation-with-an-async-result) |
| 21 | A context menu with rich rows | [Menu with a reaction strip](#21-menu-with-a-reaction-strip) |

## 1. Settings section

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

## 2. Info sheet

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

## 3. Empty state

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

## 4. Inline states that keep their size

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

## 5. Glass badge with a rolling counter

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

## 6. List insert and remove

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

## 7. Floating glass controls over full-bleed content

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

## 8. Header with text-colour buttons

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

## 9. Navigation bar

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

## 10. Changing numbers and labels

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

## 11. Expand and collapse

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

## 12. Pane switch toward the chosen tab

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

## 13. Skeleton that hands over to content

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

## 14. Entrance with Reduce Motion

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

## 15. Loading in a button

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

## 16. Waiting in a row, a switch and a menu's row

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

## 17. Toast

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

## 18. Success

```loom
import ui

func saved() { ui.success(1) }

Screen {
    Card { Row(id: "save") { RowTitle(text: "Save Changes"); Spacer() }.onTap { saved() } }
}
```

## 19. Tooltip at an element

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

## 20. Confirmation with an async result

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

## 21. Menu with a reaction strip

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
