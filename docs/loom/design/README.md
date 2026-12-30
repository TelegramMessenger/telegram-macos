# Design guidelines (Loom)

How the current screens look on macOS, Linux and Windows, and which Loom components produce that look. Build new UI from these parts so every screen feels like the same app.

**Start with [guidelines.md](guidelines.md)**: the owner's accepted and rejected designs as checkable rules (layout, motion, glass), the anti-patterns with fixes, before/after pictures and the self-review checklist. [snippets.md](snippets.md) has 14 compiled recipes. Where this page and the guidelines disagree, the guidelines are newer.

Agents read the compact version: `loom docs design` (the `design` topic of `tools/loom/loom docs` and of the `loom_docs` tool). It holds the rules, compiled snippets and tables of components, colours, fonts, spacing, radii and motion measured from the prelude, the theme and every app screen. `tools/loom/design-guide.py` generates it from `tools/loom/design-guide.template.md` into `packages/LoomTelegram/Sources/LoomTelegram/Resources/design.md`; rerun `python3 -I tools/loom/design-guide.py` after editing the template or after a large UI change, and `DesignGuideTests` compiles every snippet. All components named here live in the Telegram prelude, [`packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom`](../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom) (documented in [prelude.md](../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.md)). Compile with `--prelude-telegram`.

Reference screens worth copying:

| Pattern | Screen |
|---|---|
| Modal with hero, details card, pill button | `packages/WalletUI/Sources/WalletUI/Loom/wallet.transaction.loom` |
| Modal with search, list and inline states | `packages/LoomPlugins/Sources/LoomPlugins/Loom/plugin.url.loom` |
| Settings page | `packages/SettingsUI/Sources/SettingsUI/Loom/settings.general.loom` |
| Settings empty state | `settings.personalchannel.loom`, `plugin.settings.loom` |
| Empty search inside a modal | `packages/FeatureScreensUI/Sources/FeatureScreensUI/Loom/share.modal.loom` |
| Glass close on a custom header | `premium.boarding.loom`, `settings.themepreview.loom` |

## 1. Foundations

### Colors: theme tokens only

UI chrome never uses hex. Use tokens, they follow the user's theme and dark mode automatically.

| Token | Use |
|---|---|
| `.background` | Page and modal background (grouped grey in settings) |
| `.card` | Cards on top of `.background` |
| `.surface` | Inset fields and secondary fills inside cards |
| `.text` | Primary text |
| `.secondary` | Subtitles, values, descriptions inside cards |
| `.listGray` | Section headers, footers, empty-state text on the page background |
| `.grayIcon` | Neutral icons, spinners in rows |
| `.accent` / `.accentText` | Links, action rows, primary buttons and the text on them |
| `.red` | Destructive action rows and buttons only |
| `.separator` / `Divider()` | Row separators |
| `.highlight` | Pressed rows (`Row` sets it) |

Tints: `color(.accent, 0.12)` for a soft accent fill (icon tiles, badges), `"text@0.1"` for neutral filled buttons. Hex is acceptable only for content that is not theme chrome (gift art, wallpapers, brand gradients).

### Typography

| Role | Loom |
|---|---|
| Modal title | `.font(size: 14, weight: "medium")`, centered (`ModalHeader` does it) |
| Hero title in a modal | 20–22 pt `medium` |
| Row title / row value | `.font(.row)` (via `RowTitle`, `RowValue`) |
| Body / description | `.font(.body)` (13 pt) |
| Secondary line in a row | `.font(size: 12).color(.secondary)` |
| Section header / footer | `.font(.caption)` `.color(.listGray)` (via `Header`, `Footer`) |
| Empty-state title | `.font(size: 15, weight: .medium)` |
| Button text | 13 pt `medium` (via `ModalWideButton`, `BarTextButton` 14 pt) |

No bold 19 pt left-aligned titles; no titles larger than 22 pt outside heroes.

### Spacing scale

4 · 6 · 8 · 10 · 12 · 14 · 16 · 20 · 30. The important ones:

- Page side inset: **20**, `pageInset` (`Card` pads `pageInset` horizontally; modal content too).
- Row inner padding: **14** horizontally, `rowInset` (`Row`, `RowSeparator`).
- Row height: **40**, `listRowHeight` (`Row`'s default).
- Between sections: **20**, `sectionGap` (`SectionGap()`).
- Header text starts at **34**, `headerInset` (`Header`, `Footer`), aligned with the row text inside the card.
- Modal bottom button: 20 from the sides and the bottom.

These names are constants declared at the top of the Telegram prelude (`prelude.loom`), visible in every screen without an import. Use them for these roles instead of the number, so a spacing change made in the prelude reaches every screen; the table is in `loom docs prelude` under "Design constants".

### Radii

- Cards: **20**, `cardCornerRadius` (`Card`). Inset fields: 20 with `curve: "continuous"`.
- Icon tiles: 10 (36–42 pt tile), 18 (60 pt tile), always `curve: "continuous"`.
- Buttons: capsules (`height / 2`, or `.glass(radius: 999)`).
- Modal chrome buttons: 36 pt circles, `.glass(radius: 18)` or `radius: 999`.

### Glass

Glass (`.glass(radius:, tint:, appearance:, interactive:)`) is for floating chrome: modal close/more buttons, navigation bar buttons (`BarBack`, `BarImageButton`, `BarTextButton`), modal bottom buttons (`ModalButtons` with `glass: true`). Badges and small pills use dark baked glass, and controls over full-bleed media (a map, a photo) float as glass ([guidelines §4](guidelines.md#4-glass)). Content (rows, cards, lists) is never glass. Chrome buttons use `appearance: "chrome"`; the primary button uses `tint: .accent` (or `.red` when destructive).

## 2. Modal anatomy

![Modal with results](img/modal-search-results.png) ![Inline state](img/modal-inline-error.png) ![Dark](img/modal-dark.png)

```
┌──────────────────────────────────────┐
│ (×)        Centered title       (…)  │  header 56: ModalHeader
│                                      │
│  hero / search field                 │  20 pt side inset
│  ╭──────── content card ────────╮    │  Card (radius 20)
│  ╰──────────────────────────────╯    │
│                                      │
│  ( ═══════ Primary action ═══════ )  │  bar 60: 40 pt pill, 20 inset
└──────────────────────────────────────┘
```

- **Close**: top-left, 36 pt glass circle, `icon.glassClose` (or `icon.modalClose` inside `ModalPage`). 10 pt from the edge, vertically centered in the 56 pt header. Emits `close`. There is no Cancel button. **Back** is the same glass circle with `icon.navigationBack`.
- **Header over scrolling content**: a `variableBlur` backdrop, `BarFade` and the title, with content scrolling under it. A solid fill with a divider is the old style. Snippet: `loom docs design "Header over scrolling content"`.
- **Title**: centered, 14 pt medium, `.text`; optional subtitle 13 pt `.secondary`.
- **More**: optional glass `…` top-right (`rightImage:` + `rightChrome: true`), emits `right`.
- **Content**: cards on `.background`, hero centered, text centered.
- **Primary button**: full-width pill, 40 pt high, 20 pt insets, glass tinted `.accent`, white 13 pt medium text. Secondary actions are a neutral glass pill in the same place (`appearance: "chrome"`, text `.text`), or a centered accent `TextButton` link above the bar (“What’s Gram?” in the wallet).
- **Height**: fixed or `frame(minHeight:)`; switching between loading, empty and results must not resize the modal.

Whole modal in one component:

```loom
ModalPage(height: 520, title: l10n("Plugins.Add"), accept: l10n("Common.Done"), enabled: canSave) {
    ScrollView {
        VStack(spacing: 0) {
            Spacer().frame(height: 56)
            Card { SwitchRow(title: l10n("X.Option"), on: option, id: "option") }
            Footer(text: l10n("X.OptionInfo"))
        }
    }
}
```

Custom layout with the standard header (from `plugin.url.loom`):

```loom
ZStack(alignment: .topLeading) {
    VStack(spacing: 0, alignment: .leading) {
        Spacer().frame(height: 56)
        content
        HStack(spacing: 0) {
            ModalWideButton(title: l10n("Plugins.SignedFile"), color: "text", height: 40).onTap { emit("file") }
                .glass(radius: 999, appearance: "chrome", interactive: true)
        }.padding(h: 20, top: 8, bottom: 20).fillWidth()
    }.fillWidth().fillHeight()
    ModalHeader(title: l10n("Plugins.Add"), closeImage: "icon.glassClose")
}.frame(minHeight: 520).fillWidth().fillHeight().background(.background)
```

Standalone close button on a hero header:

```loom
ImageButton(image: "icon.glassClose", width: 36, height: 36, scale: 1.03).glass(radius: 18).onTap { emit("close") }
```

Primary pill alone: `ModalButtons(accept: title)` (single layout) or `ModalWideButton(title:, color: "accentText").glass(radius: 999, tint: .accent, interactive: true)`. Two buttons: `ModalButtons(accept:, cancel:, layout: "glass")`.

## 3. Settings pages

![Settings page](img/settings-general.png)

```loom
Screen {
    SectionGap()
    Header(text: l10n("Settings.Section"))
    Card {
        Row(id: "item") { RowIcon(name: "icon.settingsGeneral"); RowTitle(text: l10n("X.Item")); Spacer(); RowValue(text: value); RowNext() }
        RowSeparator(inset: 34)
        SwitchRow(title: l10n("X.Toggle"), on: on, id: "toggle")
    }
    Footer(text: l10n("X.Footer"))
}
```

- Page: `Screen` (grouped `.background`, scrolls, 20 pt bottom).
- Sections: `Header` (caps caption, `.listGray`) → `Card` → optional `Footer`; `SectionGap()` (20) between sections.
- Rows: 40 pt (`Row`), 44–50 pt for peer rows (`PeerRow`), 14 pt inner padding.
- Icons: 24 pt colored square app icons (`RowIcon`, `icon.settings*`), 10 pt to the title; the separator then starts after the icon (`RowSeparator(inset: 34)`).
- Trailing: `RowValue` (`.secondary`) + `RowNext()`, or a `Toggle` (`SwitchRow`), or `RowCheck` for single choice.
- Actions: `ActionRow(title:, id:)` accent text; destructive `color: "red"` in its own card at the end.
- Navigation bar actions go in the bar (`meta done = "..."`), not as buttons inside the page.
- Inputs: `InputRow` inside a `Card`; errors under it with `InputError` only for field validation.

## 4. Empty states

Two variants, both centered on the page background (no card around them):

**Page / settings** (`plugin.settings.loom`, `settings.personalchannel.loom`):

```loom
VStack(spacing: 0, alignment: .center) {
    Media("frames:app.duck_empty:loop").frame(width: 120, height: 120)
    Text(l10n("X.EmptyTitle")).font(size: 15, weight: .medium).color(.text).textAlign(.center).padding(top: 16).fillWidth()
    Text(l10n("X.EmptyText")).font(.body).color(.listGray).textAlign(.center).padding(top: 6).frame(maxWidth: 340)
}.padding(h: 40, top: 30, bottom: 24).frame(minHeight: 250).fillWidth()
Card { ActionRow(title: l10n("X.Add"), id: "add") }
```

**Inside a list or modal** (`share.modal.loom`, `plugin.url.loom`): duck 100–120 pt (`"frames:app.duck_empty:once"` to play once), title 15 medium, text 13 `.secondary`, centered between `Spacer()`s with `frame(minHeight: 240–280)` so the modal does not jump.

- Feature intros use a feature sticker instead of the duck: `StickerHeader(source: "frames:app.<feature>:once", text: ...)`.
- A search that found nothing: `SearchEmpty(query:)`, or `SearchEmptyWords(query:)` under the duck. Not before the list is loaded and the server has answered.
- Loading uses the same box with a `Spinner()` (28–36 pt) or `LoadingState()`.
- Errors that block the whole content (service unavailable, network) are the same inline state with a title and a hint what to do next, never a red sentence.
- Lottie needs the host's media factory (`context.loomMedia`); a package-owned `LoomView` must receive it (see `LoomPluginInterface.settingsMedia`).

## 5. Search fields and tabs

- Search in a page: `SearchRow(text: $query, placeholder:)` inside a `Card`, or as the first element under the header.
- Search in a modal: `SearchField(placeholder, text: $query)` with 20 pt side inset, under the 56 pt header, filtering as you type (`onChange`). No separate "Search" button.
- Segmented choice: `SegmentBar(titles:, selected:, width:)` (28 pt, card-colored thumb) or `SegmentFitBar`; full-width tabs with an underline: `TabStrip`.

## 6. Dark mode and themes

Everything above follows the theme if you use tokens. Check every new screen with `tools/loom/loom shot <screen> --dark out.png` (or a `dark` scenario in `<screen>.mock.json`) and in the app with a dark theme. Do not draw shadows that only make sense on white; glass handles depth.

## 7. Motion

- State changes: `.animation(duration: 0.2, curve: "easeOut")`; appearance/disappearance `.transition(.fade)`.
- Press feedback: `pressScale(1.03)` on buttons and chrome, `pressColor(.highlight)` on rows (built into `Row`).
- Lottie empty states play once (`:once`) or loop subtly; respect `motion.reduced()` with `:still` where the screen reads it.
- No layout jumps: reserve heights (min heights, fixed bars) instead of animating content into place.

## 8. Don't

- System-looking AppKit sheets: left-aligned bold title, rectangular blue buttons in the corners, Cancel at the bottom right. Use the modal anatomy above.
- Red error text as the only feedback. Use an inline state (icon or duck + title + text) or `InputError` under the specific field.
- Bare buttons floating in a page without modal chrome or a card; rectangular 10 pt-radius filled buttons for page actions (use `ActionRow` or the bar).
- Fixed hex colors for UI chrome, `NSColor` literals or system blue.
- Legacy table look: full-width white rows with hairlines to the edge, no section cards, 11 pt grey headers without the 34 pt inset.
- Cards around empty states, or empty states that change the modal height.
- Mixed corner radii, custom chrome sizes (close buttons other than 36 pt), titles in the modal content when the header already has one.

## Verifying

- Headless: add `<screen>.mock.json` scenarios and run `tools/loom/loom shot <screen> --scenario <name> out.png` (the engine's bare `loomc` has no Telegram prelude or libraries).
- Live: `tools/tgdev/tgdev open settings/<section>` then `tools/tgdev/tgdev shot -o out.png` ([dev-inspector.md](../tools/dev-inspector.md)).
