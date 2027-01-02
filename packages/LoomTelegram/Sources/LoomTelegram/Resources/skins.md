# Creating a Telegram skin

This is Telegram's skin reference: the style keys, tokens, palette keys, drawer functions and agent tools (`loom docs telegram-skins`). The model behind it (contracts, `BuiltIn()`, inheritance, trust, the compile pipeline) is `loom docs skins`; the architecture is `docs/loom/skins/architecture.md` and the step-by-step guide `docs/loom/skins/authoring.md`.

Use Settings → Appearance → More → Skin. Choose Telegram Desktop, import a file, or choose Built-in to reset the design. Telegram remembers the choice for the current app profile. To recover from a hidden picker, press ⌘⌥⇧R in Telegram. To start with Built-in before any skin loads, quit Telegram and launch it with the argument `-ResetSkin`. Import a new version with the same id to update it.

## Describe a design to an agent

In Settings → General → Connect AI Tools, turn on Allow AI Tools and approve pairing in Telegram. The editor can stay closed. Turning the switch off stops the listener. Unlock Telegram before using a skin tool. Tell the agent what to change, for example “Make a compact desktop design with violet accents and square bubbles.”

1. Call `loom_skin_create` with `{"skin":"violet-desk","title":"Violet Desk","template":"desktop-base","brief":"compact desktop violet"}`. `template` is `empty` or an official skin to extend: `desktop-base` (box modals, flat bars, no bottom tab bar) or `tdesktop`; every component and token of the parent applies until the draft overrides it. `brief` picks starter tokens from compact, airy, rounded, high contrast, mint and violet; pass a template, a brief or both. Drafts are format 2 packages.
2. Call `loom_skin_list` and `loom_skin_read` with the chosen id as `skin`. `selected` is the user's own choice, `previewing` the draft shown live, `official` the skins a draft can extend. Each pairing has up to 16 editable drafts. Removing a tool or pairing it again deletes its old drafts. Session drafts expire with their pairing. Installed packages are read-only. Built-in has no source.
3. Use `loom_skin_set_tokens` with `{"skin":"violet-desk","style":{"tokens":{"pageInset":14,"rowInset":12,"headerInset":26},"day":{"accent":"#7446BC"},"night":{"accent":"#BD9BFF"}},"theme":{"icons":{"chat_header_translate":"accentIcon"}}}`. Keys merge within sections. Set a key to null to inherit the default again.
4. Find what to replace with `loom_skin_contracts`: `{"query":"bubble","skin":"violet-desk"}` lists matching contracts with their signature, events, ids, roles, `protected` and `implementedBy` (the draft, a parent or `builtin`). Read the default with `loom_component`. Write the implementation with `loom_skin_override` and the complete component; the tool records its contract version in `manifest.contracts`. Protected contracts belong to official skins only.
5. Add a drawer with `loom_skin_add_screen`. Send `{"skin":"violet-desk","screen":"drawer","slot":"chatList.leading","source":"import skin\nButton { Text(\"Saved Messages\").font(.row).color(.accent) }.onTap { skin.open(\"saved\") }.id(\"saved\").padding(h: pageInset, top: 20)"}`. Use an empty source to remove the screen and its slots.
6. Call `loom_skin_validate` with `{"skin":"violet-desk"}`. Fix every entry in `problems`: each has the failure `key`, `kind` (component, parent component, screen, replacement or package), the message and, for source errors, `line`, `column` and the `excerpt` of that line in your source. Call `loom_skin_screenshot` with `{"skin":"violet-desk","screens":["drawer","settings.root","chatlist.list"]}` for offline day and night PNGs. Request one to four ids. Live chats, account data, window controls and native media are excluded.
7. `loom_skin_preview` checks the current bytes again and applies them in every window until the user picks a skin, `loom_skin_reset` or a restart. While a draft is the preview, every valid edit of it applies again at once (`live: true` in the reply); an invalid edit keeps the last good preview. `loom_skin_reset` takes no arguments and returns to the user's own choice, Built-in unless the user picked a skin. `loom_skin_delete` removes a draft and ends its preview. `loom_skin_export` returns the skin as a folder: write every entry of files unchanged as UTF-8 to folder/path. Share that folder and import it through Appearance to keep it. `loom_skin_import` accepts files (a folder) or source (a .tgskin) for a new draft with an unused id.

## Worked examples

Each line is a tool followed by its arguments. Use a fresh id each time. Finish with validate, screenshot and preview as above. Find the examples with `loom_examples` and a query such as `skins` or `airy rounded`.

### Compact desktop

```
loom_skin_create {"skin":"desk-blue","brief":"compact desktop"}
loom_skin_set_tokens {"skin":"desk-blue","style":{"tokens":{"chatRowHeight":56,"listRowHeight":38,"cardCornerRadius":8},"sidebarWidth":320,"titlebar":{"style":"filled","color":"card","text":"Telegram"},"motion":{"duration":200,"curve":"desktop"},"presentations":{"settings.root":"modal","peerinfo.root":"modal"}}}
```

### Airy rounded

```
loom_skin_create {"skin":"mint-air","brief":"airy rounded mint"}
loom_skin_set_tokens {"skin":"mint-air","style":{"tokens":{"pageInset":24,"rowInset":16,"headerInset":40,"cardCornerRadius":24,"listRowHeight":48},"day":{"accent":"#08795D"},"night":{"accent":"#63D8AF"}}}
loom_skin_override {"skin":"mint-air","component":"SectionGap","source":"component SectionGap() { Spacer().frame(height: 28) }"}
```

### High contrast

```
loom_skin_create {"skin":"clear-ink","brief":"high contrast"}
loom_skin_set_tokens {"skin":"clear-ink","style":{"tokens":{"fontSize":15,"rowFontSize":16,"listRowHeight":48},"day":{"card":"#FFFFFF","text":"#000000","accent":"#004893"},"night":{"card":"#101215","text":"#FFFFFF","accent":"#8ED7FF"},"motion":{"duration":0},"glass":"flat"}}
```

### Square bubbles

A desktop design whose message bubbles are 4-point rounded rectangles without a tail, with a violet accent. `BubbleFrame` keeps the host's geometry and fill; only the shape changes. The message history resolves through the skin like any other screen: the palette applies at once, and a chat opened after the preview draws the new shape.

```
loom_skin_create {"skin":"square-desk","template":"desktop-base"}
loom_skin_set_tokens {"skin":"square-desk","style":{"palette":{"day":{"accent":"#7347BE","bubbleBackground_outgoing":"#EFE6FB"},"night":{"accent":"#C3A4FF","bubbleBackground_outgoing":"#4A3474"}}}}
loom_skin_override {"skin":"square-desk","component":"BubbleFrame","source":"component BubbleFrame(b, m, flip = true, torn = false, fly = nil, selected = false) {\n    ZStack(alignment: .topLeading) {\n        if startsWith(b.fm, \"#\") { BubbleFill(c: b.fm, w: b.w, h: b.h).animation(m) } else { Image(b.fill).contentMode(b.fm).frame(width: b.w, height: b.h).animation(m) }\n    }.frame(width: b.w, height: b.h).cornerRadius(4).clip().offset(x: torn ? 0 : b.x, y: torn ? 0 : b.y).flipsForRightToLeft(flip).animation(torn ? nil : m)\n}"}
```

## Start from the example

Copy `skins/tdesktop` to a new folder and change the id, author and name in `manifest.json`. `theme.json` holds icon roles and slots, `style.json` the tokens and window keys, `palette.json` the colours with day and night side by side, and `components/<Contract>.loom` one component each. Appearance imports the folder directly; `python3 -B skins/pack.py my-folder --output my-folder.tgskin` packs it into one file, and `--check` refuses unformatted sources. The packer includes top-level screen files and files under `replacements/` and derives the contract versions from `components/`. It leaves out mocks and tests. A file named `drawer.loom` becomes the screen `drawer` in this package.

A .tgskin file contains a UTF-8 JSON object. This minimal package changes the spacing.

```json
{
  "formatVersion": 1,
  "manifest": {
    "id": "sample",
    "name": "Sample",
    "author": "Example",
    "version": 1,
    "minimumBuild": 0,
    "maximumBuild": 99999999,
    "minimumLoom": 9,
    "maximumLoom": 10
  },
  "style": {
    "tokens": {"pageInset": 16, "rowInset": 12, "listRowHeight": 38}
  }
}
```

The current file format is version 2 (see "Format 2 manifest and inheritance" below); version 1 still loads, and packages without formatVersion use version 1. The manifest version counts design revisions. Use a lowercase screen id and a positive integer version. The app build and Loom document format ranges are inclusive. The ids builtin, add and tdesktop are reserved. A profile can install up to 16 imports.

The app sends source to the XPC compiler. The complete package can occupy up to 2 MiB. Each of the 32 screens and replacements combined can use up to 128 KiB of source. There can be 2,048 component definitions, each naming its contract version in `manifest.contracts`, so an imported skin may restyle every contract that isn't `protected`. Protected implementations in a copy of an official skin are listed in the failures and the parent's stay. The component text of the whole chain has about 1.6 MiB. Binary Loom input is rejected. The optional `assets` map accepts up to 32 entries. Each contains width and height in pixels from 1 through 256 and a base64 string named rgba containing exactly four bytes per pixel in RGBA order, up to 1 MiB decoded in total. Display the image with `Image("asset.logo")` for the key logo.

## Styling a family of screens

The integer keys in `style.tokens` follow these ranges.

| Token | Range | Effect |
| --- | --- | --- |
| pageInset | 0–48 | Page and modal side margin, and the side margin of profile cards (the legacy profile rows measure their text at the card width) |
| infoInset | 0–48 | Side margin of the text, buttons and options of info and alert bodies (`InfoColumn`, `InfoSheet` blocks), pageInset unless set; a skin whose pages run edge to edge (pageInset 0) sets it so the text keeps clear of the box edge |
| rowInset | 0–40 | Horizontal row padding |
| headerInset | 0–88 | Section label margin, usually pageInset plus rowInset |
| sectionGap | 0–60 | Vertical gap between groups |
| listRowHeight | 32–72 | Plain row height |
| cardCornerRadius | 0–36 | Card corner radius |
| profileValueLeading | 0–100 | Leading inset for profile values and captions. The document reserves the same space when wrapping text. The default is 14. |
| profileValueSize | 10–24 | Point size of ordinary profile values. Omit for the row text style. Notes retain the rich text font. |
| profileCardRadius | 0–36 | Profile card corner radius in points. The default is 26. Use 0 for square corners. |
| profileCompactHeader | 0–1 | Place profile actions above the music and balance pills in a compact cover. Defaults to 0. |
| profileAvatarSize | 60–120 | Diameter of the compact cover photo in points. Defaults to 120. |
| profileGiftGlass | 0–1 | Use glass for orbiting profile gifts. Defaults to 1. |
| profileMediaList | 0–1 | Open media categories from a list on the profile. Defaults to 0 for inline media tabs. |
| fileRowPhoto | 32–80 | Picture of a file in the shared files of a profile, 40 by default |
| fileRowGap | 4–24 | Space between that picture and the name, 10 by default |
| fileRowTop | 0–20 | Space above the picture, 12 by default |
| fileRowBottom | 0–20 | Space below the picture, 12 by default |
| fileRowTitleTop | 0–12 | Distance of the name from the top of the picture, 2 by default |
| fileRowDate | 0–1 | Write a shared file with `ProfileFileText`, where the date has a line of its own (1), or with the size and the date in one line under the name (0, the default) |
| memberRowHeight | 48–80 | Height of a member in the profile of a group, 64 by default |
| memberPhoto | 32–56 | Picture of that member, 51 by default |
| memberRowInset | 8–28 | Space at both sides of that row, 20 by default |
| memberRowGap | 8–24 | Space between the picture and the name, 16 by default |
| memberHeaderHeight | 48–72 | Height of the row Members above them, 62 by default |
| memberHeaderIcon | 20–40 | Icon of that row; its title stands above the names, 35 by default |
| profileFieldLayout | 0–1 | Present contact information in the compact field order. Defaults to 0. |
| profileColoredBody | 0–1 | Whether a coloured profile tints the info cards and shared media below the header. The default is 1; set 0 for a header-only coloured cover. |
| profileCardWidth | 320–1600 | Widest profile card (peer info rows and cards), 674 by default; set it high with pageInset 0 for an edge-to-edge profile column |
| pickerRowHeight, pickerRowPhoto, pickerRowInset | 32–72, 24–56, 0–24 | Peer picker rows (create group members, choose peers): row height, avatar size and leading inset, 42, 32 and 10 by default |
| menuIconGap | 4–24 | Space between a menu item's 18 point icon and its title, 6 by default; rows without an icon in a menu with icons indent by 18 plus this gap |
| menuReaderPhoto | 18–40 | Photo of a person in the submenu of those who read or reacted to a message. 18, the default, shows the date in place of the name under the pointer; with a larger photo the row is 10 points higher than it and the date stands under the name |
| menuReadersPhoto, menuReadersStep | 18–28, 10–28 | The overlapping photos at the end of the row that opens that submenu, and the distance from one to the next: 18 and 16 by default |
| walletCardFlight | 0–1 | Use the slide and turn presentation for a profile balance card. Defaults to 0. |
| walletCardInset | 0–80 | Side margins of the card on the wallet home; 0 uses infoInset. Default 0 |
| walletCardFold | 0–1 | Fold the card on the wallet home against its lower edge while the page scrolls, for a solid title bar. 0 shrinks it towards its middle. Default 0 |
| walletActionInset | 0–80 | Side margins of the wallet home's buttons; 0 uses infoInset. Default 0 |
| walletRowInset | 8–30 | Side margins of a transaction row on the wallet home. Default 14 |
| walletRowAvatar | 32–48 | Side of a transaction row's picture; above 40 it stands at the top of the row. Default 40 |
| walletRowText | 12–15 | Size of the lines below a transaction row's title; above 13 the currency mark sits lower with them. Default 13 |
| walletRowGap | 0–6 | Space below a transaction row's title; the date gets one point more. Default 2 |
| giftDetailWidth | 0–480 | Collectible gift dialog width with an integrated action button. Zero keeps the standard modal footer. |
| toastMeasureInWindow | 0–1 | Measure toasts within the window instead of using an unbounded layout. |
| newsInterestSemibold | 0–1 | Measure the News interest label using semibold (1) or medium (0, default). |
| newsInterestLeading, newsInterestGap | 0–24 | Leading chip padding and heading gap in the interest picker. Defaults are 12 and 11. |
| newsRowInset, newsRowPadding | 0–32 | Compact News row content insets on each side and above and below the content. Defaults are 14 and 12. |
| newsRowRuleEnd | 0–32 | Trailing inset of the compact row separator. Defaults to newsRowInset. |
| newsRowMargin, newsRowSpacing | 0–24, 0–16 | Portions of the horizontal and vertical insets outside the interactive row. Defaults are 8 and 3. |
| newsAuthorGap, newsThumbGap | 0–24, 0–32 | Gaps before the author and thumbnail. Defaults are 6 and 12. |
| newsPreviewLines, newsThumbSize | 1–3, 0–120 | Line limit with a preview and square preview size. Defaults are 3 and 72. Zero sizes the preview to the header and text lines. |
| compactPlayer | 0–1 | Use a full-width 36 point playback strip and compact playlist. |
| storyFilesFirst | 0–1 | Choose photos and videos before the story window opens, without the camera. |
| messageMenuLayout | 0–1 | Group message actions in reading order with a compact reaction strip and direct forwarding. |
| chatStackBack | 0–1 | Show a back action on nested chat pages. |
| alertShowsAppName | 0–1 | Title a box that has no title of its own with the app's name. At 0 it has no title bar, unless that bar holds its only close button. |
| chatDateCalendar | 0–1 | Use the chat history calendar for date jumps. |
| datePillFullWidth | 0–1 | Center chat dates across the visible history width. |
| messageShareAlways | 0–1 | Keep the round share button beside a post in sight. By default it appears under the pointer. |
| datePillFullDate | 0–1 | Show the month and day in semibold for chat dates, including today. |
| folderSettingsLayout | 0–1 | Use two-line folder rows and radio controls for tab placement and appearance. |
| proxySettingsLayout | 0–1 | Show proxy choices and servers in a compact dialog with footer actions. |
| languagePackLayout | 0–1 | Use 56-point language rows with the native name first and no separators. |
| accountInfoLayout | 0–1 | Present account settings with a separate name editor and inline bio. |
| dataStorageLayout | 0–1 | Group automatic downloads by chat type and use compact storage controls. |
| notificationSettingsLayout | 0–1 | Give notification categories separate sound and tone controls and full-sized exception rows. |
| mediaSendDialog | 0–1 | Use the compact media preview with caption and dialog actions (1). Defaults to 0. |
| suggestionsLayout | 0–1 | Show the people, hashtags, commands and stickers suggested while typing in a list as wide as the chat that stands on the input field, with rows of 40 points (1). Emoji keep a small card of their own. Defaults to 0. |
| pickerLayout | 0–1 | Draw the panel of emoji, stickers and GIFs as Telegram Desktop does (1): a plate of 34 by 32 points under the emoji and one under the sticker that the pointer is on, a plate of 28 points under the chosen category, grey icons at full strength, the lock and the Add button of a set nearer to the edges. Defaults to 0. |
| chatThemePanelHeight | 160–320 | Height of the chat's Select Theme panel with its margins; the messages end above it. Defaults to 230. |
| chatThemePreviewWidth, chatThemePreviewHeight | 60–120, 60–140 | Size of a theme preview in that panel. Defaults to 70 by 80; every tile is 10 points wider and higher. |
| themePreviewHeight | 55–120 | Height of a theme preview in the settings; it is 80 points wide. Defaults to 55. |
| callWindowLayout | 0–1 | Lay out the window of a call as Telegram Desktop does: a photo of 160 points, the name and the status under it, buttons 68 points apart and the signal bars beside the emoji key. Defaults to 0. |
| authLayout | 0–1 | Lay out the steps of signing in as Telegram Desktop does: a column of 300 points from the left with the title, the text, the fields and the button at fixed places, and an arrow back at the top left. Defaults to 0. |
| similarChannelsLayout | 0–1 | Show the similar channels of a chat with 50-point photos in a card of at most 424 by 128 points (1). Defaults to 0. |
| menuAtPointer | 0–1 | Open an activated button’s menu at the pointer event. Keyboard activation retains the button anchor. Defaults to 0. |
| buttonPointer | 0–1 | Use a pointing hand for enabled buttons and tap targets without an explicit cursor. Defaults to 0. |
| buttonFeedback | 0–1 | Provide hover and ripple defaults for buttons without custom feedback. Defaults to 0. |
| buttonHoverFallback | 0–1 | With buttonFeedback enabled, set to 0 to keep press ripples and use only explicitly declared hover colors. Defaults to 1. |
| buttonPressScale | 0–1 | Set to 0 to keep controls and text at their original size on press. Hover colors and ripples still work. Defaults to 1, which honors each control’s press scale. |
| menuConsumeOutsideClick | 0–1 | Set to 1 to dismiss menus on an outside press and consume the click. On macOS defaults to 0 (click-through); elsewhere omitting the token consumes the click; set to 0 explicitly for click-through. |
| menuRim | 0–1 | Set to 0 to hide the menu outline while keeping the panel shadow. Defaults to 1. |
| tooltipPadH, tooltipPadV | 2–24, 0–16 | Side and top padding of an anchored tooltip around its text (`TooltipText`), 12 and 6 by default |
| tooltipGap, tooltipEdge | 0–24, 0–40 | Space between an anchored tooltip and its anchor, and the least space between the tooltip and the window sides, 4 and 10 by default; density doesn't scale them |
| density | 80–125 percent | Scale the six measurements above, the picker row metrics, menuIconGap, the tooltip padding, profileCardRadius and profileCardWidth |
| fontSize | 11–20 | Text size in points: the body font of every Loom screen, menus, toasts, header panels and the chat list search field, and the app's text size for messages, service messages and the composer while the skin is active |
| rowFontSize | 12–22 | Row label size in points |
| chatRowHeight | 48–84 | Chat row height, 70 keeps the original layout |
| chatRowForumHeight | 48–120 | Height of a forum's row in the main chat list when chatRowHeight is set: the topics and the last message take two lines under the name. Without it a forum row is chatRowHeight tall |
| chatRowTaggedHeight | 48–100 | Height of a chat row that shows folder tags when chatRowHeight is set: the preview moves up to 42 above the bottom and the tags sit 20 above it, from the text column. Without it a dense row hides its tags |
| chatTopicRowHeight, chatTopicIcon, chatTopicTextLeading | 40–84, 16–48, 28–100 | With chatRowHeight set, a forum topic row in the chat list is chatTopicRowHeight tall with its topic icon chatTopicIcon wide at the top and the text from chatTopicTextLeading (icon + 19 by default); the name sits at (height − 40) / 2 and the preview 22 below it. Without chatTopicRowHeight a topic row takes the chat row layout |
| chatArchiveBarHeight | 24–60 | Height of the collapsed archive bar at the top of the chat list; with it the bar spans the full row and `ArchiveSummary` gets the archive's unread count. Without it the bar is 35 tall with a 5 pt inset |
| searchSectionHeight | 16–40 | Height of the section bars between chat list search results (Recent, Chats, Global search, Messages), 20 by default |
| storyStripPhoto, storyStripCompactPhoto | 32–56, 16–28 | Size of a photo in the open and in the closed strip of stories over the chat list, 44 and 20 by default |
| storyStripStep | 12–24 | Distance between the photos of the closed strip, 12 by default |
| storyStripGap, storyStripLeading | 4–24, 0–24 | Gap between the rings of the open strip and the space before the first one; without the gap the strip spreads a few stories over its width |
| storyStripPhotoTop, storyStripTitleTop, storyStripTitleSize | 3–16, 42–76, 9–14 | The name begins `storyStripTitleTop - storyStripPhotoTop - storyStripPhoto` under the photo, 7 by default, in text of `storyStripTitleSize`, 10 by default |
| searchTabsHeight | 28–44 | Height of the row of search tabs (Chats, Topics, Apps, …); the bar under the selected tab begins 3 above its end, 30 by default |
| searchRowHeight, searchPhoto | 40–72, 28–56 | Height of a chat or contact row in the chat list search and its userpic size, 50 and 36 by default |
| searchMessageHeight | 40–90 | Height of a message result in the chat list search, 70 by default; a skin whose `SearchMessageLayout` picks the dialog layout lays it out with the chatRow tokens |
| searchTopPeersHeight, searchTopPeerPhoto | 60–100, 32–56 | Height of the frequent contacts strip on the search start page and its userpic size, 84 and 45 by default |
| chatNameFontSize | 11–18 | Chat name size in the chat list, in points |
| modalCornerRadius | 0–24 | Corner radius of modals such as confirmations, pickers, boxes and settings or profile opened as a modal |
| modalHeaderHeight | 40–72 | Height of the title bar of a modal whose header the modal chrome draws, 56 by default; density doesn't scale it. `modal.chrome` publishes it as `meta headerHeight`, and the modal host lays the content out under it |
| modalFooterHeight | 44–72 | Height of the button bar of a modal, 60 by default; density doesn't scale it. `modal.chrome` publishes it as `meta footerHeight`; a screen's own `meta buttonHeight` still wins |
| viewerArrowReach | 60–120 | How near to the left or right edge of the media viewer the pointer wakes its arrow. Defaults to 80 points. |
| viewerThumbWidth, viewerThumbGap, viewerThumbRoom | 24–80, 0–12, 0–24 | In the album strip of the media viewer: the width of a picture other than the current one, the gap between two such pictures and the gap on either side of the current one. Default to 40, 4 and 4 points. |
| viewerDirect | 0–1 | Present the full-screen viewer directly without waiting for a thumbnail transition. Defaults to 0. |
| viewerControlsHeight, viewerContentInset | 120–200, 54–200 | Media viewer control height and space below the media, defaulting to 150 and 95 points. |
| viewerBackdropWhite, viewerBackdropAlpha | 0–255, 128–255 | Grayscale backdrop and opacity. The default is black at 90% opacity. |
| viewerFade, viewerIdleDelay, viewerHideDuration, viewerShowDuration | 0–500, 0–10000, 0–1000, 0–1000 | Milliseconds for the viewer transition, pointer inactivity, hiding and revealing the bar. The default delay of zero keeps controls visible. |
| alertWidth, alertOptionsWidth | 280–480, 280–560 | Width of an alert, 280 and 350 by default; density doesn't scale them. `alerts.modal` measures its buttons and options and takes at least alertWidth, wider for long buttons, and up to alertOptionsWidth for long options |
| bubbleRadius | 0–24 | Message bubble corner radius, 16 by default |
| bubbleRadiusSmall | 0–24 | Corner radius on the side where a bubble touches a grouped neighbour, at most bubbleRadius, 8 by default |
| bubbleLinkUnderline | 0–1 | 0 shows links in message bubbles without a line under them. A link in the same colour as the text keeps its line. 1 by default |
| bubbleCodeColor | 0–1 | 1 writes code in message bubbles in `monospacedCodeBubble_*` and `monospacedPreBubble_*` of the palette. 0, the default, writes it in the colour of the text |
| metaFontSize | 9–16 | Size of the time, edited mark, views and admin rank in bubbles, 11 by default |
| nameFontWeight | 400–700 | Weight of the author name, the "via @bot" line and the accented "Forwarded from" header at the top of a bubble: 400 regular, 500 medium (the default, from `chat.history.fonts`), 600 semibold, 700 bold |
| channelPostName | 0–1 | 1 puts the name of the channel at the top of each of its posts, above "Forwarded from". 0 by default |
| bubblePadding | 4–24 | Horizontal text padding inside a message bubble, 11 by default |
| chatHeaderHeight | 40–80 | Height of the chat header bar when `chatHeader.layout` is bar, 54 by default |
| pinnedPanelHeight | 32–64 | Height of the pinned message panel under the chat header, 40 by default |
| callPanelHeight | 32–64 | Height of the group call panel under the chat header, 40 by default |
| requestsPanelHeight | 28–64 | Height of the join requests panel under the chat header, 36 by default |
| translatePanelHeight | 28–64 | Height of the translate panel under the chat header, 36 by default |
| chatHeaderSearchFirst | 0–1 | 1 puts the chat header search button before the call button |
| chatHeaderStartsCall | 0–1 | 1 shows the call button in the header of a group or channel to everybody who may start a video chat there. 0 by default: only a running empty call has the button |
| headerIconOpacity | 0–100 | Opacity in percent of the chat header bar's action and back icons, 40 by default. Use 100 with `theme.icons` roles to draw them in a solid colour |
| peerSidebarWidth | 292–392 | Enables a profile pane in wide chats. Omit to keep the standard presentation. |
| headerMenuOverlap | 0–10 | How far the chat header bar's trailing menu button overlaps the button before it, 0 by default; the other action buttons move toward the menu by this much |
| headerTitleX | 0–40 | Leading inset of the chat header bar's title when there is no back button or avatar, 16 by default |
| headerTitleTop, headerStatusTop | 0–40 | Tops of the chat header bar's title and status lines from the top of the bar; without them the two lines centre in the bar |
| pinnedButtonHeight | 0–36 | Height of the button in the pinned message panel; its label then takes at most 120 points and half the height on both sides. 0 keeps a button around the whole label |
| pinnedContentInset | 8–40 | Leading inset of the pinned message panel's text and thumbnail column, 24 by default (the text starts 8 points further in) |
| allChatsUnread | 0–1 | 1 shows the number of unread chats outside the archive on All Chats in the folder column, like on every other folder |
| chatListBarHeight | 0–80 | With a drawer slot (`chatList.leading`), the main chat list header is one row this tall: the drawer button, then the search field with the stories and the proxy button inside it. The folder column puts the drawer button in a block of the same height at its top. An archive without a search field takes this height too. 0 keeps the two-row header |
| chatListSearchHeight, chatListSearchInset, chatListSearchLead | 24–48, 0–24, 30–80 | The one-row search field's height, its side margins, and its leading edge when the drawer button shares the row (38, 12 and 48 by default) |
| headerTitleLeading, archiveSearch | 0–1 | 1 puts the chat list title at the leading edge after the back button; 0 removes the archive's search field |
| scrollButtonDistance | 80–1000 | How far above the last message the button that returns to it appears, 80 by default |
| scrollButtonRight, scrollButtonBottom | 0–40 | From the circle of that button to the right edge and to the composer, 11 and 17 by default |
| scrollButtonStep | 44–80 | From one of the round buttons (mentions, reactions, votes) to the one above it. Without it they stand 50 and 56 apart |
| topicColumnWidth | 56–120 | Width of the vertical topic column beside a forum or monoforum chat, 80 by default; each tab comes from the `MonoforumTab` contract |
| composerHeight | 40–80 | Height of the composer bar with one line of text when `composer.layout` is bar, 52 by default; the buttons stay centred in it |
| composerEdge | 0–24 | Space between the window side and the attach and send buttons, 2 in a bar and 12 otherwise |
| composerGap | 0–20 | Space between the attach button, the text field and the send button, 2 in a bar and 10 otherwise |
| composerTextInset | 0–24 | Space between the start of the composer's text field and its text and placeholder, 12 by default |
| composerSendAsGap | 0–16 | Extra space between the send-as avatar and the text it precedes, added to composerTextInset, 0 by default |
| composerRule | 0–2 | Thickness of the line above the composer bar, 1 by default; 0 keeps the bar without a line |
| composerIconOpacity | 0–100 | Opacity in percent of the attach, emoji and field icons in the composer bar, 40 by default. Use 100 with `theme.icons` roles to draw them in a solid colour |
| composerBotMenuHeight | 24–40 | Height of a bot's menu button left of the attach button, 30 in a bar and 34 otherwise |
| composerBotMenuInset | 0–16 | Space between composerEdge and the bot menu button, 6 in a bar and 3 otherwise |
| composerBotMenuGap | 0–16 | Space after the bot menu button, added to composerGap before the attach button, 0 in a bar and 3 otherwise |
| composerBotMenuPadding | 16–64 | Width the bot menu button adds to its title, both sides together, 24 in a bar and 44 otherwise. Below the icon size plus 14 the button shows the title alone, centred, and its icon only when it has no title |
| replyKeyHeight | 28–48 | Height of a button of a bot's reply keyboard, 34 by default |
| replyKeyGap | 0–12 | Space between those buttons, across and down, 2 by default |
| replyKeyFont | 11–17 | Font size of those buttons, 12 by default |
| replyKeyPadding | 0–16 | Space at each side of a button's title, 4 by default |
| paidStarSize | 8–24 | Side of the star on the paid send button of a channel with paid messages, 12 by default; the button widens with it. Draw a different star with the `chat_input_star` icon (or recolour it with a `theme.icons` role) |
| emojiPanelWidth | 280–480 | Width of the emoji, sticker and GIF popover, 350 by default |
| emojiPanelMinHeight, emojiPanelMaxHeight | 200–640, 300–900 | Height limits of the popover, 300 and 550 by default |
| emojiPanelHeightRatio | 30–100 | Popover height as a percent of the space above the emoji button, less 20 points; without it the popover is the window height less 250 |
| emojiPanelOverhang | −40–80 | How far the popover's right edge passes the emoji button's right edge; without it the popover's right edge is 5 points past the text field |
| emojiPanelGap | −40–40 | Space between the top of the emoji button and the bottom of the popover, 17 by default |
| emojiCellWidth, emojiCellHeight, emojiGridInset | 30–64, 30–64, 0–24 | The smallest width of an emoji cell in the emoji panel, the height of its rows and the space on both sides of the grid: 40, 34 and 10 by default. The columns share what is left. The grid of a reaction popup keeps its own sizes. |
| stickerCellSize | 0–120 | The smallest width of a square sticker cell in the sticker panel, whose picture keeps 3 points free on every side. 0, the default, fits pictures of about 60 to 76 points with 10 points between them. |
| pickerHeadingHeight | 0–48 | The height of every section heading of the emoji and sticker panels. 0, the default, gives each kind its own. |
| pickerSearchHeight, pickerSearchTop, pickerSearchBottom | 24–40, 0–24, 0–24 | The search field above the emoji, stickers and GIFs, and the space over and under it: 30, 8 and 8 by default |
| pickerTabWidth, pickerTabsInset | 28–48, 0–12 | The width of a pack in the bar of the emoji and sticker panels, and the space over and under the packs when that bar is at the bottom: 36 and 4 by default |
| pickerMoreHeight | 0–40 | The height of the filled button that opens the rest of an emoji pack, as wide as its number. 0, the default, is a quiet button of the size of a cell. |
| emojiSidebarInset | 0–16 | Top, bottom and trailing margin of the docked emoji, sticker and GIF panel, 8 by default. |
| emojiPanelReveal | 0–1 | Reveal the emoji, sticker and GIF panel from the bottom right (1) or use the default spring zoom (0). |
| historyInset | 0–32 | Message history margin on the leading side (and on the trailing side of outgoing bubbles), 13 by default |
| bubbleMaxWidth | 320–600 | Widest text column of a message bubble, 450 by default |
| avatarColumn | 28–56 | Space the author's userpic reserves before a bubble, 36 by default |
| servicePill | 0–1 | 1 keeps the pill behind service messages and light text on dates when the chat has no wallpaper or one plain color. 0 by default |
| servicePillHorizontalInset | 4–20 | Space before and after the text of date pills, service messages and the comments separator in the message history; by default 10 in service messages and 8 in the others |
| dateRowHeight | 24–48 | Height of a date separator row in the message history and of the floating date, 30 by default |
| datePillBottomInset | 0–20 | Padding below the date text. Defaults to the vertical service text inset. |
| datePillTop | 0–20 | Distance from the top of that row to its date pill; 0 by default centres the pill |
| unreadRowHeight | 24–64 | Height of the unread messages row in the message history, 32 by default; `UnreadSeparator` gets it as `height`, and with bubbleGroupGap it sets the space between the bar and the bubbles around it |
| historyBottomInset | 0–40 | Space between the last row of the message history and the top of the composer (a bubble ends bubbleGroupGap − 2 above its row's bottom). Without it the history ends 8 above a composer 52 or taller, and at least 60 above the window bottom |
| forwardHeaderAccent | 0–1 | 1 draws the whole "Forwarded from" header of a bubble semibold in the bubble's reply title colour (`chatReplyTitleBubble_*`); 0 by default: regular, grey in outgoing bubbles, with the name in medium |
| reactionFileTint | 0–1 | 1 paints reaction chips inside bubbles like file buttons: unchosen chips take the bubble's file colour (`fileActivityBackgroundBubble_*`) at 12% incoming and 18% outgoing with reply-title text (`chatReplyTitleBubble_*`), chosen chips the full file colour with its icon colour (`fileActivityForegroundBubble_*`); 0 by default keeps accent and grey-text chips at 15% |
| reactionIcon | 14–24 | Side of the emoji in a reaction chip under a message, 16 by default |
| reactionLeading, reactionTrailing | 2–16 | Space before the emoji and after the counter of a chip, 10 by default; the trailing one follows the leading one |
| reactionPadding | 1–8 | Space above and below the emoji of a chip, 5 by default: a chip is reactionIcon + 2 × reactionPadding high |
| reactionCounterGap | 0–10 | Space between the emoji and the counter of a chip, 5 by default |
| reactionGap | 0–12 | Space between chips and between their rows, 5 by default |
| reactionAvatarStep | 8–20 | From one avatar to the next in a chip that shows who reacted; with it the avatars stand 1 from the emoji and from the end. Without it they step by 12 |
| reactionOutset | 0–8 | How far to the left of the text the chips inside a bubble begin, 0 by default |
| linkCardPadding | 0–8 | Added to the 3 points above, 8 before and 5 under the text of a link preview in a message, and half of it to the 6 after it. 0 by default |
| quoteRadius | 0–10 | Corners of a quote and of a block of code inside a text, 3 by default |
| servicePhotoSize | 60–240 | Side of the picture under a message that the photo of a chat changed, 200 by default |
| serviceTopMargin | 0–20 | Empty space above a service message, added to its own margins, 0 by default |
| inlineButtonHeight | 28–44 | Height of a button under a message of a bot, 34 by default |
| inlineButtonInset | 2–16 | Least space at both sides of the text of such a button, 4 by default |
| historyWideWidth | 0–1600 | History width from which the wide layout applies: every bubble, outgoing too, sits on the leading side with its tail there. 0, the default, never |
| historyColumn | 0–1200 | Width of the wide layout's column, anchored at the leading edge: date pills, the unread bar and comment separators centre in it. 0 uses the whole width |
| bubbleGap, bubbleGroupGap | 2–16, 2–32 | Space between two bubbles of one author's group, and between the last bubble of a group and the next row; 4 and 4 by default |
| avatarSize, avatarLeft, avatarLift | 24–48, 0–32, 0–8 | The author's userpic beside bubbles: its side, its distance from the leading edge and how far its bottom sits above the bubble's bottom; 36, 13 and 1 by default. In the wide layout an own message that reserves the column shows its userpic too |
| fileButton, fileButtonGap | 32–56, 4–20 | The round play or download button of a file, voice or music message, and the space between it and the name; 40 and 10 by default |
| commentsHeight, commentsAvatar, commentsAvatarStep, commentsAvatarCut | 32–56, 16–32, 8–32, 0–8 | A channel post's comments button: its height, the size of the recent repliers' userpics, the distance between two userpics and the ring cut out of a userpic under its neighbour; 42, 22, 18 and 3 by default. `CommentsBar` draws the button and reads the last three from `f.mx` |
| replyLeadingInset, replyTrailingInset, replyVerticalInset, replyMinimumHeight | 4–20, 2–16, 0–8, 30–48 | The reply plate inside a message: the space from its left edge (the bar is part of it) to the sender and the excerpt, the space after them, above and below them, and the plate's least height; 8, 6, 2 and 38 by default (in `chat.history.metrics`) |
| replyThumbnailSize, replyThumbnailLeft, replyThumbnailTop, replyThumbnailGap, replyThumbnailRadius | 18–36, 4–20, 0–8, 2–12, 0–8 | Square image extent, origin, space to the sender and corner radius. The loading tile and the text cutout share these measurements. |
| statusGap | 0–12 | Space before each part of a message's status line (the time, the delivery marks, the sending clock, the failed mark, the views eye, the signature, the edited label), 2 by default |
| statusIconGap, statusViewsGap | 0–12, 0–16 | Space between the views eye and the view count, 2 by default; extra space after the view count and signature before the next status part, 4 by default |
| statusIconRise | 0–6 | How far the views eye sits above the centre of the status line, 0 by default. The `chat.history.status` document lays out every status line with these tokens, so a skin aligns its icons there instead of shifting them inside an SVG |
| wideAvatars | 0–2 | Which messages the wide layout gives a userpic beside the bubble: 0 only those that have one in the narrow layout, 1 own messages in groups too, 2 every message, private chats included; 1 by default. Text, media, file, voice, music, round video, sticker, location and card rows all follow it |
| visibilityIcon, visibilityInset, visibilityGap | 12–22, 0–12, 0–10 | Icon size, side padding and gap in the message visibility label. Defaults are 18, 5 and 1. |
| visibilityHeight, visibilityBottom, visibilityFont, visibilityWeight | 16–32, 0–16, 11–16, 500–600 | Label height, bottom space, font size and weight. Defaults are 20, 10, 12 and 500. |
| photoBubbleMinimum, photoMinimumHeight, videoMaxWidth | 100–240, 40–160, 240–480 | Minimum photo width inside a bubble, minimum photo height and landscape video width limit. Defaults are 100, 46 and 420. |
| mediaCornerInset, mediaCaptionGap, mediaDateGap, mediaReactionGap | 0–3, 4–16, 4–24, 0–16 | Photo and video edge inset, caption gap, time clearance and reaction gap. Defaults are 1, 7, 10 and 4. |
| stickerReactionGap, bareMediaReactionGap | 0–16 | From a sticker, and from a photo, video or album without a bubble, to the reactions under it. Without them 4, in lists 7 under a sticker |
| mediaAdaptiveWidth | 0–1 | Set to 1 to fit chat photos and videos within the media bounds without upscaling small sources. Single media bubbles can widen to accommodate measured captions and reactions. |
| mediaOverlayInset | 0–16 | Distance from the media edges to the timestamp pill. Omit to use the message timestamp offsets. |
| albumMaxWidth, albumMaxHeight, albumGap, albumBareGap | 240–480, 240–480, 0–8, 0–8 | Album bounds and spacing with and without a bubble. Defaults are 360, 320, 2 and 4. |
| mediaMaxSize, stickerSize, roundVideoSize | 240–480, 128–320, 160–360 | Largest side of a photo or video in a message, of a sticker, and of a round video message; 320, 208 and 280 by default. Animated emoji keep 112 |
| groupWindow, groupRoundVideos | 60–3600, 0–1 | How the history groups one author's consecutive messages, which then share one userpic at the bottom of the run and the tighter bubbleGap: the longest pause in seconds between two messages of a run, 600 by default; 1 lets round video messages join the run like any message, while 0, the default, gives each round video its own run. Stickers, cards, files and media always follow the author and time rule |
| selectionCheckOffset | 0–60 | Space for a message check beside the bubble. A positive value keeps wide rows stationary and anchors checks to the message column. Zero preserves the standard slide. |
| selectionCheckBottom | 0–20 | Where the round check of a message sits while messages are selected: 0, the default, centres it beside the bubble; a larger value aligns it with the bubble's bottom, this many points above it, the way tdesktop does (5) |
| storiesCollapsedSize, storiesCollapsedShift, storiesCollapsedMax | 16–40, 8–24, 1–5 | Collapsed stories: avatar size, step and count |
| storiesBelowSearch | 0–1 | With a one-row header (`chatListBarHeight`), 1 keeps the search row on top and reveals the stories strip under it, the collapsed avatars sliding out of the search field; 0, the default, reveals the strip above the search row |
| chatRowAvatar, chatRowTextLeading, chatRowTitleTop, chatRowTextTop | 28–64, 40–100, 0–30, 16–50 | Condensed chat row avatar size, text start and line positions |
| chatRowSenderAvatar, chatRowPostAuthor | 0–1 | 0 drops the small avatar before a group sender's name; 0 names no author for a channel post shown in a group row (a community). Both 1 by default |
| chatRowMarkGap, chatRowMentionShift | 0–12, 0–12 | Space between a chat row's unread marks, badge and pin, 4 by default; how far the mention mark moves away from an unread badge beside it, 5 by default |
| chatRowTopicPitch | 16–30 | Distance between the topic line and the message line of a forum's row in the main chat list when chatRowHeight is set: `ChatListTopicChip` gets a plate that reaches over both lines. Without it the row keeps the built-in topic lines |
| chatRowDraftDetails | 0–1 | 1 shows a draft that has no text yet, such as a reply that was only begun, as the word Draft after an arrow, and the time of every draft in its row; the open chat keeps its draft, and a chat with unread messages shows its last message instead |
| chatRowTopicIconSpaces, chatRowTopicIconShift | 1–4, 0–8 | Spaces between a topic's icon and its name in the chat list, 1 by default; how far the first icon of a row with an unread topic moves to the left, 5 by default |
| drawerWidth | 200–360 | Width of the `chatList.leading` drawer |
| dockedBars | 0–1 | 1 docks the downloads bar and the update button to the bottom of the chat list column at full width, 46 high, instead of floating capsules, and keeps the connection sign 2 pt from its lower left corner |
| selectionInHeader | 0–1 | Where the actions for selected messages go: 0, the default, replaces the composer with them; 1 draws them in the chat header bar (`ChatSelectionActions` over the title and buttons) and keeps the composer's input. The header and the composer read the same token, so the choice stays in one place |
| searchInHeader | 0–1 | Where the search inside a chat goes: 0, the default, opens it as a row under the header; 1 needs a header bar (`chatHeaderHeight`), puts the field over the title and buttons and draws the calendar, the person, the counter and the arrows over the composer, whose draft stays |
| callBarHeight | 32–48 | Height of the call bar above the chat during a call, 35 by default |
| callBarInset | 0–16 | Margin around the call bar, 12 by default; 0 draws it flush as a full-width strip |

Every token also reaches the chat list shell as one `tokens` record, so the header plan reads the chat list header tokens. The chat list reads chatRowHeight, chatNameFontSize and the chatRow tokens. The chat header document reads the four panel heights and reports them to the host, which lays out the history under them. Modals read modalCornerRadius. The chat header bar reads chatHeaderHeight. The composer reads the composer and emojiPanel tokens. The message history reads bubbleRadius, bubbleRadiusSmall and `style.bubbleTail` (ios, tdesktop or none: the curved tail, a 6 by 10 point tail on a square corner, or no tail) for the bubble mask, and sizes the sender name, forward header and comments row with fontSize and the time with metaFontSize. Without them it keeps the sizes in `chat.history.fonts`. The message history also reads every token named like a key of `chat.history.metrics` (its `meta` keys and the keys of its `row` record: historyInset, bubblePadding, bubbleMaxWidth, avatarColumn, historyWideWidth, historyColumn, bubbleGap, bubbleGroupGap, avatarSize, avatarLeft, avatarLift, fileButton, fileButtonGap, wideAvatars, mediaMaxSize, stickerSize, roundVideoSize, commentsHeight, commentsAvatar, commentsAvatarStep, commentsAvatarCut, groupWindow, groupRoundVideos, selectionCheckBottom) in place of that key. It reads the keys of `chat.history.status`'s `statusBuiltIn` table (statusGap, statusIconGap, statusViewsGap, statusIconRise) the same way: the status line of every bubble, list row and sticker is laid out in that document from them. The native chat style record also carries the optional boolean `style.bubbles`. Recolour the chat with `style.palette` below and change its chrome with the keys in the next section.

`style.fontFamily` picks one of the families the app ships: system, rounded, serif, monospaced, helveticaNeue, avenirNext, or openSans (Open Sans, bundled with the app under the SIL Open Font License for the tdesktop skin). It reaches every Loom screen and the native text while the skin is active, unless the user chose a family other than System in Appearance. A skin can't ship font files, because the app parses untrusted bytes only in XPC services.

A few texts can't follow fontSize. Message times under bubbles follow metaFontSize instead. Chat titles, such as Chats above the chat list, are headings and keep theirs. While a skin sets fontSize, the Appearance text size slider has no effect; the stored setting returns when the skin is removed.

Density scales the six prelude measurements. An explicit value wins. Use `style.day` and `style.night` to map theme names such as accent to six-digit #RRGGBB strings (keys under "Recolour Loom screens"). Use `glass` set to flat for flat surfaces in Loom screens, classic for flat Loom surfaces plus the app's solid chrome everywhere (chat header and composer as full-width bars, solid sidebars and menus, as when the user turns Liquid Glass off in Power Saving), or default to keep the host rendering. Classic never turns glass on: it only adds to the user's own setting, and choosing Built-in restores it. A signed baseline provides the source for recompilation after an app update. If the source is unavailable the app can still show the bundled screen. Personal component overrides take precedence.

## Chat chrome, menus, scrollbars, toasts, motion and wallpaper

These keys sit next to `tokens` in `style`. Each one is optional. Leave a key out to keep the built-in look. The compiler rejects unknown keys and values out of range.

```json
"chatHeader": {"layout": "bar", "avatar": false, "panels": "bar"},
"composer": {"layout": "bar"},
"tabBar": "hidden",
"chatListButtons": "title",
"modal": "box",
"menu": {"radius": 8, "padding": 8, "itemHeight": 30, "day": {"background": "#FFFFFF", "separator": "#F1F1F1"}, "night": {"background": "#17212B", "separator": "#232F39"}},
"scrollbar": {"width": 4, "radius": 2, "inset": 3, "top": 6, "bottom": 6, "hoverWidth": 4, "hold": 1000, "fade": 150, "day": "#00000053", "night": "#FFFFFF53"},
"toast": {"fadeIn": 200, "fadeOut": 1000, "duration": 1500},
"motion": {"curve": "easeOutCirc", "duration": 200, "layer": 200, "section": 240, "sectionShift": 100, "menuShow": 200, "menuHide": 150},
"wallpaper": {"day": {"colors": ["#DBDDBB", "#6BA587", "#D5D88D", "#88B884"], "pattern": true, "intensity": 50}, "night": {"colors": ["#0E1621"]}}
```

| Key | Values | Effect |
| --- | --- | --- |
| `chatHeader.layout` | bubbles or bar | bubbles keeps the floating glass pills. bar draws one full-width bar `chatHeaderHeight` tall with a bottom line, the title and status at the left, and the call, search and menu buttons at the right |
| `chatHeader.panels` | bubbles or bar | bubbles keeps the floating glass panels under the header (pinned message, translate, join, report, group call, requests). bar draws them as flat full-width strips on the card colour directly under the header, each with a hairline below, and keeps the pinned message out of the title row: the pinned message has an accent bar and an accent title, and the translate bar shows its title in accent semibold. Panel heights come from the `*PanelHeight` tokens; each panel's content is centred in its height |
| `chatHeader.avatar` | true or false | Show the peer photo next to the title in the bar. Forum topics always show their icon |
| `composer.layout` | bubbles or bar | bar draws the composer as one full-width bar with a top line: attach at the left, a flat text field, emoji and send or voice at the right |
| `composer.panels` | bubbles or bar | bar draws the panels that replace the composer as flat content of the composer bar instead of floating pills: the channel, join, start bot and unblock bars become one full-width text button that highlights on hover, their extra buttons such as gift lose their circles, and select mode shows Forward and Delete with the selected count at the left and Cancel at the right. Use it with `composer.layout` bar |
| `tabBar` | floating or hidden | hidden removes the bottom tab bar and its inset on every tab. Contacts, calls and settings then open as `presentations` gives them (`contacts.list`, `calls.recent`, `settings.root`; a page without an entry is pushed into the main column), and News stays a page the user leaves through a folder in the sidebar; open them from a drawer with `skin.open` |
| `chatListButtons` | search or title | Deprecated `sidebar` means `chatListBarHeight` 59. search keeps the drawer button and the back button at the left of the chat list's search field. title moves them, and the open mini apps button, to the left end of the title row on every chat list (main list, folders, archive, saved messages, forum topics), so the search field spans the full width |
| `modal` | default or box | box draws confirmations, alerts and modals as desktop boxes: the title at the top left, no close button, square checkboxes in a flat list without cards, and flat Cancel and action text buttons at the bottom right; the corner radius stays `modalCornerRadius`. Protected and locked screens, the confirmations and alerts among them, take it only from an official skin |
| `menu.radius` | 0–16 | Corner radius of context and app menus, 12 by default |
| `menu.padding` | 0–16 | Space above the first and below the last item, 5 by default |
| `menu.itemHeight` | 22–44 | Height of a plain menu item, 26 by default |
| `menu.day`, `menu.night` | `background`, `separator`, `text`, `icon` | Menu fill, separator, item title and item glyph colours as `#RRGGBB` or `#RRGGBBAA`; titles and glyphs are the text colour at 85 percent by default |
| `menu.stage` | The same keys and `hover` | Colours of a menu over the media viewer or a story, by day and by night; the night colours without it. `hover` takes the place of the theme colour `menuHover` there |
| `scrollbar.width` | 2–12 | Width of the scroll indicator in Loom screens, 3 by default |
| `scrollbar.radius` | 0–6 | Corner radius of the indicator, half the width by default |
| `scrollbar.inset` | 0–8 | Gap between the indicator and the edge, 2 by default |
| `scrollbar.top`, `scrollbar.bottom` | 0–16 | Gap between the indicator track and the visible content's top or bottom. The track then starts below a header that overlays the scroll view (box headers, page bars, the chat list's search) and ends above a footer or composer, and keeps this many points from them. Leave them out to let the indicator run under the header and footer as built in |
| `scrollbar.hoverWidth` | 2–12 | Width of the indicator under the pointer and while dragged, 7 by default (or `scrollbar.width` if wider) |
| `scrollbar.hold`, `scrollbar.fade` | 300–5000, 0–1000 | Milliseconds the indicator stays after the last scroll step and then fades out, 1000 and 300 by default |
| `scrollbar.day`, `scrollbar.night` | colour | Indicator colour as `#RRGGBB` or `#RRGGBBAA` |
| `accents.day`, `accents.night` | 1–12 `#RRGGBB` colours | Colours that Settings offers for each look, the own accent of the skin first. A chosen colour recolours the day or night colours of the skin whose hue is within 15 degrees of the first one, as Telegram Desktop does. Names, photos, red and green keep their colours. Without the key the first colour is the `palette` accent and the others are the built-in list |
| `toast.fadeIn` | 0–1000 | Milliseconds the toast fades in, linear, instead of the built-in spring; 0 keeps the spring |
| `toast.fadeOut` | 0–2000 | Milliseconds the toast fades out after its time is up, before it closes; 0 closes at once |
| `toast.duration` | 1000–10000 | Milliseconds a toast stays before it fades out when the caller gives no time, instead of the reading time (5 to 10 seconds); success badges keep 1 second |
| `motion.duration` | 0–350 | Milliseconds the drawer slides in and out, 230 by default |
| `motion.curve` | standard, easeOut, easeInOut, desktop or easeOutCirc | Curve of the drawer slide and, with `motion.section`, of page slides. easeOutCirc is cubic-bezier(0, 0.55, 0.45, 1), within 0.2% of `sqrt(1 − (1 − t)²)`; with it the drawer scrim fades in on the same curve and out linearly |
| `motion.layer` | 0–600 | Milliseconds a box, alert, confirmation or layer presentation fades in and out: the box opacity is linear, the dim follows easeOutCirc in and is linear out, with no slide, spring or morph from the pressed control. Full-screen modals keep their own motion |
| `motion.section` | 0–600 | Milliseconds a pushed page slides over the one under it (and back), and a cancelled swipe back settles, on `motion.curve`, instead of the 0.4 s spring |
| `motion.sectionShift` | 0–400 | Points the page under a pushed page moves, during a push, a pop and a swipe back, a third of the width by default |
| `motion.header` | 0–600 | Milliseconds a call, player or other top bar slides in or out above the pages, and the pages move under it, ease-out, 200 by default |
| `motion.menuShow` | 0–600 | Milliseconds a context menu or submenu unfolds from the corner nearest the pointer instead of the spring bubble: its clip grows from half the width over 0.6 of the time and from 0.3 of the height over 0.9, and it fades in over the first 0.3, all on easeOutCirc |
| `motion.menuHide` | 0–600 | Milliseconds a menu fades out, linear, 200 by default |
| `wallpaper.day`, `wallpaper.night` | object | Chat background while the skin is active: `colors` holds 1 to 4 `#RRGGBB` colours (one is a solid colour, more make a gradient), `rotation` 0–359, `pattern` true to draw the pattern of the user's current pattern wallpaper over the colours, and `intensity` 0–100 for that pattern |

With `loom_skin_set_tokens` the menu colours merge into their theme like the palette, so `{"style":{"menu":{"night":{"separator":"#232F39"}}}}` changes one colour. The skin wallpaper never changes the user's wallpaper setting: choosing Built-in shows the user's own wallpaper again. When the user's wallpaper has no pattern, a pattern wallpaper shows its colours only. Sensitive and locked screens keep the built-in header, composer and wallpaper. The toast document (`alerts.toast`) is locked, so its timing, like its `Toast` and `ToastBadge` components, comes only from an official skin; it reads the timing as state and fades itself.

## Recolour the whole app

`style.day` and `style.night` recolour Loom screens only. `style.palette` recolours the native palette that every screen draws from, including chat bubbles, message text, links, read marks, the chat background colour, the composer, the chat header, menus and lists. It holds `day` and `night` maps from a palette key to `#RRGGBB` or `#RRGGBBAA`. The day map applies to light themes and the night map to dark ones. Keys you leave out keep the user's theme, accent colour and wallpaper.

```json
"palette": {
  "day": {"bubbleBackground_incoming": "#FFFFFF", "bubbleBackground_outgoing": "#EFFDDE", "grayTextBubble_outgoing": "#6DB566", "accentIconBubble_outgoing": "#57B84C"},
  "night": {"background": "#17212B", "chatBackground": "#0E1621", "bubbleBackground_incoming": "#182533", "bubbleBackground_outgoing": "#2B5278"}
}
```

With `loom_skin_set_tokens` each colour merges into its theme, so `{"style":{"palette":{"night":{"accent":"#6AB3F3"}}}}` changes one key, and null removes it.

| Area | Keys |
| --- | --- |
| Surfaces | `background` (cards, lists, header, composer), `listBackground` (page), `chatBackground` (chat without a wallpaper), `grayBackground` (search fields), `grayHighlight` (hover), `border` |
| Text and accent | `text`, `grayText`, `darkGrayText`, `accent`, `link`, `accentIcon`, `grayIcon`, `accentSelect` (selected chat), `badge`, `badgeMuted`, `redUI`, `greenUI` |
| Bubbles | `bubbleBackground_incoming`, `bubbleBackground_outgoing`, `bubbleBorder_*`, `textBubble_*`, `grayTextBubble_*` (time), `grayIconBubble_*`, `accentIconBubble_*` (read marks), `linkBubble_*`, `selectTextBubble_*` |
| Replies, files and voice | `chatReplyTitleBubble_*`, `chatReplyTextEnabledBubble_*`, `chatReplyTextDisabledBubble_*`, `webPreviewActivityBubble_*` (quote bars), `fileActivityBackgroundBubble_*`, `waveformForegroundBubble_*`, `waveformBackgroundBubble_*`, `monospacedPreBubble_*`, `monospacedCodeBubble_*` |

`*` stands for `incoming` and `outgoing`. Every key of the palette file format (`ColorPalette` README) is accepted; any other key is rejected. The app applies the same readability rules as an imported theme: text, icons and links too close to their background are replaced. Alpha (`#RRGGBBAA`) is kept only for overlay keys such as `grayHighlight`, `selectMessage` and `listBackground`: text, bubble and background keys are made opaque, and other keys keep at least 60% alpha. Your stored theme never changes: choosing Built-in restores it. Sensitive and locked screens keep the palette of the user's theme.

To check a palette on real chat bubbles without the app, render the drawn history in screen-lab with the skin folder: `SCREENLAB_OFFSCREEN=1 SCREENLAB_BUBBLED=1 SCREENLAB_SKIN=skins/<id> tools/screen-lab/.build/release/screen-lab --shot chatbubbles scroll-80-reply-drawn <out>`, and add `SCREENLAB_DARK=1` for night.

## Recolour Loom screens

Use day and night keys `background` (page), `card` (content), `text`, `secondary`, `accent`, `accentText`, `separator`, `highlight`, `listSelection`, `listSelectionText`, `listSelectionGray`, `listSelectionBadge` and `listSelectionBadgeText` (an accent tag such as NEW on a selected row), `chatBadge`, `chatBadgeMuted`, `chatBadgeMutedIcon` (the assistant icon on a muted badge, `text` in a monochrome theme and `card` otherwise), `chatBadgeSelected` and `chatBadgeSelectedText`, `chatTagSelected` and `chatTagSelectedText` (a folder tag on a selected row: inverted, or the monochrome tag colours, `surface`-like fill and `text`, in a monochrome theme), and the seven author name colours `peerNameRed`, `peerNameOrange`, `peerNameViolet`, `peerNameGreen`, `peerNameCyan`, `peerNameLightBlue` and `peerNameBlue` (from the `groupPeerName*` palette keys unless the skin sets them), up to 96 keys per theme.

Role keys name one visual each. A role the skin doesn't set takes the key in brackets, from the skin when it sets that key, otherwise from the app theme, so the built-in look doesn't change. Only `shadowLine`, `dangerHover`, `toast` and `serviceBackground` accept `#RRGGBBAA`.

| Area | Keys |
| --- | --- |
| Service pills | `serviceBackground` (emptyChatService), `serviceText` (emptyChatServiceText): the app derives both defaults from the wallpaper |
| Chat list | `chatName` (text), `chatListHover` (highlight), `onlineDot` (accent), `delivery` (accentIcon), `draftLabel` (red), `chatListService` (secondary: media and service previews), `chatListPreview` and `chatListDate` (secondary, for a skin's `ChatListText` roles), `chatListArchiveName` (text: unread chat names in the archive row), `sectionBar` (surface), `sectionBarText` (secondary), `storyUnreadStart`, `storyUnreadEnd`, `storyCloseStart`, `storyCloseEnd` (close friends), `storyLiveStart`, `storyLiveEnd`, `storyRead` (the story ring colours, on every screen) |
| Folder sidebar | `sidebar` (background), `sidebarSelected` (clear), `sidebarIcon`, `sidebarText` (text), `sidebarIconSelected`, `sidebarTextSelected`, `sidebarBadge` (accent), `sidebarBadgeMuted` (grayIcon) |
| Search field | `searchField`, `searchFieldFocused` (surface), `searchFieldBorder` (separator) |
| Scroll buttons | `scrollButton` (card), `scrollButtonHover` (highlight), `scrollButtonRipple` (track), `scrollButtonIcon` (grayIcon: the arrow of the chat list button) |
| Controls and boxes | `accentFill` (accent), `filledButton` (accent), `filledButtonHover` (accentHighlight), `filledButtonText` (accentText), `buttonHover`, `buttonRipple`, `dangerHover` (highlight), `controlOff` (grayIcon), `toggleOff` (track), `boxTitle`, `rowText` (text), `panelBackground` (card) |
| Lines and overlays | `divider` (background), `shadowLine` (separator), `tooltip`, `toast` (background), `tooltipText`, `toastText` (text), `toastLink` (accent), `tooltipBorder` (separator) | A filled titlebar uses a palette key from `color` (default card) and text Telegram or Telegram Desktop; `unread: true` appends the unread count as `Telegram (3)`, the dock badge number. Use system to restore platform chrome. These labels keep the window identifiable. The presentations map is keyed by screen id, at most 64 entries: any page that is pushed by default (a Loom screen opened through the screen registry, `LoomScreens.open` or `navigate.*`, and the native roots `settings.root`, `peerinfo.root`, `contacts.list`, `calls.recent`) opens as a box over the window instead. The compose flows `group.create` and `channel.create` then run their steps (member picker, name, channel intro and link setup) inside that one box. The key `*` is the rule for every other push into the main window's column: with `{"kind": "modal"}` or a layer record, a Loom screen pushed there opens as that box, and a push while a skin box is shown goes into the box's navigation (back arrow and title in the box header). A screen's own entry wins, and `default` keeps it in the column. Chats, native pages and documents with `meta column = true` stay in the column and close the skin's boxes, as Telegram Desktop hides its layers when a chat opens. Every skin box, layers included, is the only header of the pages it runs: `ModalChromeHeader` gets the top page's title, a back arrow (`left`) past the first page and a close button (`right.close`) unless the page has a done action, and the pages' own navigation bars are hidden; a layer's first page (Settings, a profile) and a native first page without a navigation bar (Contacts, whose own header holds its title, sort and search) keep their own header, and the box header starts at the second page. Every implementation must keep the constant ids and host events of the bundled `modal.chrome` and `navigation.bar` (`modal.letter`, `navigation.edge`, `navigationBack`, `navigationAction`), or the app silently draws the built-in chrome ("screen contract changed"). The compiler accepts any valid screen id, so a skin keeps loading on a build that lacks a screen; `tools/skins/verify` refuses an id that names no Loom document and no `LoomSkinHost.present` host, and protected and locked screens ignore the entry unless the skin is official. A value is `modal`, `default` or a record. `{"kind": "modal", "width": 430, "height": 700, "margin": 16, "verticalMargin": 28}` (these are the defaults) centres a box `min(window width − 2 × margin, width)` wide and `min(window height − 2 × verticalMargin, height)` tall. `{"kind": "layer", "width": 392, "margin": 48, "top": [24, 20, 40], "anchor": "bottom", "animation": "fade", "dim": "#0000007F"}` places the box `min(window width − 2 × margin, width)` wide, `clamp(window height / top[0], top[1], top[2])` from the top, down to the window bottom with `anchor: bottom`. Both kinds take `animation: fade` (fade in instead of rising) and `dim` (the window dim, `#RRGGBBAA`, or two of them as `day|night`). Ranges: width 240–720, height 240–1200, margin and verticalMargin 0–120. The modal chrome document (`modal.chrome.loom`) computes both frames; the host only passes the window size. Windows under 340 × 400 keep navigation. The surface under the navigation bar of every pushed page (main column, boxes and layers) is the protected `NavigationBarSurface` contract, drawn by LoomNative's `navigation.bar.loom` from the bar's width, height, where the content starts (`inset`) and whether content scrolls under the bar with blur on (`blur`): the built-in look places the native fade and blur (`Media("navigation:edge")`), and an official skin draws a flat title bar or its own glass; the host builds that document only while the active chain implements the contract, so the built-in look costs nothing. The same document draws the bar's back button, title and actions through the protected `NavigationBarContent(bar, width, height, leading)` contract: `bar.back` (`kind` back or close, `label`), `bar.title` and `bar.status`, and `bar.actions` (`id`, `title` or `image`, `label`, `enabled`, `hidden`, `loading`, `menu`), each nil when the page draws that side itself; emit `navigationBack` and `navigationAction(id)`. While a skin implements it, the native back, title and glass buttons it covers are removed. Drawer, box, page and menu timing come from `motion` (see the chrome table). Reduce Motion wins for the drawer and for layer presentations.

## Skin API: contracts

Telegram's screens call contract components for every part a platform draws differently: modal headers and footers, alert messages, options and buttons, header panel strips, composer bars, chat list title rows. A skin replaces a contract with its own markup; the screen's logic stays the same. The design rules are in `docs/loom/skins/architecture.md`.

- `contracts.json` next to this file lists every contract: parameters and defaults, events, element ids, accessibility roles, the sizes the host reads, its version and sample props. The built-in implementation is the component of the same name in the prelude, in `families/<family>.loom` or, for the core families, `prelude.loom` (`loom docs components`).
- Put an implementation in `components` and its contract version in `manifest.contracts`: `"contracts": {"ModalFooter": 1}`.
- Keep the parameters and defaults exactly. Emit only the listed events, keep the listed ids and roles, and keep the listed sizes.
- Write presentation only: no `state`, `on`, `func`, `import` or library calls. Hover, press and animation come from modifiers. Taps become events; the screen does the rest.
- `BuiltIn()` in an implementation draws the parent skin's implementation, or the built-in one, so you can change one case: `if f.subtitle != "" { BuiltIn() } else { … }`.

```loom
component AlertActions(ok, confirm, destructive = false, enabled = true, stacks = false, width = 280, okTextWidth = nil, confirmTextWidth = nil, exactWidePrimary = false, cancel = "") {
    HStack(spacing: 8, alignment: .center) {
        Spacer()
        if confirm != nil { BoxButton(title: confirm.text).onTap { emit("secondary") }.id("secondary") }
        BoxButton(title: ok, color: destructive ? "red" : "accent", enabled: enabled).onTap { emit("primary") }.id("primary")
    }.padding(leading: 14, trailing: 10, top: 10, bottom: 10).fillWidth()
}
```

A component that fails these checks, names another contract version, or doesn't compile is skipped on its own and listed in the validation failures as `component.<Name>`; the screen keeps the parent's or the built-in look. The rest of the skin still applies.

### Format 2 manifest and inheritance

```json
{
  "formatVersion": 2,
  "manifest": {"id": "violet-desk", "name": "Violet Desk", "author": "Example", "platform": "macos", "version": "1.2.0",
               "extends": "desktop-base", "contracts": {"AlertActions": 1},
               "minimumBuild": 0, "maximumBuild": 99999999, "minimumLoom": 9, "maximumLoom": 10},
  "components": {"AlertActions": "component AlertActions(…) { … }"}
}
```

- `platform` is `macos`. `version` is a semantic version; format 1's integer `N` means `N.0.0`.
- `extends` names one parent: an official skin such as `desktop-base` or `tdesktop`, or another installed package. The child's tokens, colours, window keys and icon roles apply on top of the parent's, key by key; `null` inherits the default again. Components resolve to the child's, then the parent's, then the built-in one. Chains stop at 4 levels.
- `desktop-base` is the official desktop skin other desktop skins start from: box modals, flat header and composer strips, chat list buttons in the title row, no bottom tab bar. It has no colours of its own and isn't listed in the picker.

### Icon colours

`theme.icons` maps an icon of the app theme to a colour role, so every place that draws the icon gets the skin's colour: `"theme": {"icons": {"chat_header_translate": "accentIcon", "chat_header_pinned_list": "accentIcon"}}`. Roles are native palette keys (`accentIcon`, `grayIcon`, `accent`, `text`, `grayText`, `redUI`, `greenUI`, …). Choosing Built-in restores the theme's own colours.

### Icon drawings

A skin can replace the drawing of an icon. Put one SVG per icon in the skin folder's `icons/`, named after the app's icon: an asset name (`icons/Icon_SearchField.svg`, `icons/Icon_NewMessage.svg`), a theme icon key (`icons/composeNewChat.svg`), a menu glyph (`icons/menu_copy.svg`) or a system symbol name a screen uses (`icons/gearshape.svg`). `skins/pack.py` packs the folder into the package's top-level `icons` object (`{"Icon_SearchField": "<svg …>"}`), which you can also write by hand.

- Draw in one colour (`#000`). The app tints the drawing exactly as it tints the icon it replaces, and `theme.icons` roles still apply. A multi-colour drawing keeps its colours.
- Name the drawing after the asset (`Icon_ChannelViews`) to change it everywhere: every theme icon the app makes from that asset takes it with its own tint, flip and backdrop, so one `Icon_ChannelViews.svg` replaces the views eye in messages without bubbles, in incoming and outgoing bubbles and over media, and `Icon_SettingsGeneral.svg` the glyph inside the coloured settings square. Name it after a theme icon key (`settingsGeneral`, `composeNewChat`) to replace that one finished icon instead: it is drawn alone in the key's tint, without the backdrop. A key drawing wins over the asset drawing for its icon; composed icons (profile circles, poll marks, badges) change only through their asset.
- Give the SVG the size of the icon it replaces (`width`/`height`, 1–128 pt; the bundled PNG's point size). Paths, basic shapes, groups, `use`, transforms, strokes, gradients and clips are drawn; text and images are ignored (convert text to paths), and only references inside the file (`#id`) resolve.
- Limits: 64 icons per package (512 for official skins), 32 KiB per SVG, 512 KiB of SVG per package, at most 256 elements and 8,192 path points per icon. A broken icon is listed in the failures as `icon.<name>` and keeps the parent's or the bundled drawing; a package over the count or size limit is refused.
- Icons cascade down `extends` by name. Protected, locked and sensitive screens always show the bundled icons. A name the app doesn't use is ignored.

## Override a component

Read the exact signature with `loom_component`. Call `loom_skin_override` with the skin id, component name and the full source below. Use an empty source to undo it. The same wrapper works around kits such as SettingsPage when you preserve their signature.

The top-level `components` map pairs a prelude name with a complete component definition. A contract component (see "Skin API: contracts") keeps your source as written, checked against its contract. Any other prelude component is a layout override: start with the signature from `loom docs components` and keep its parameters, defaults, content and named slots. The compiler rebuilds that layout from bounded integers and the original definition and discards the supplied source. Only SectionGap may replace its body with a spacer of fixed height. A rejected definition leaves the original component in place.

Vectors are allowed in a component. A `Path` is scaled to fit its own bounding box, so use it for shapes that fill their frame, stroked with `.border(.secondary, 1.6).lineCap("round")` or filled with `.fill(...)`; `.stroke(start:, end:)` only trims a stroke, and the compiler rejects a colour or width passed to it. An icon traced in a fixed box (a 32-point tdesktop glyph) is an `Svg` with that `viewBox`, `stroke="currentColor"` and `.color(.secondary)`, so its size and position stay exact.

For an interactive component keep the original implementation by wrapping a single `BuiltIn()` in a VStack, HStack, ZStack or Group. The compiler supplies the original body, including the host actions and named slots. Use at most four nested containers. Set spacing on VStack or HStack and optionally add one padding modifier per container. Heights, spacing and padding must be integers from 0 to 60.

```loom
component Row(id, height = listRowHeight, enabled = true) {
    VStack(spacing: 0) { BuiltIn() }.padding(h: 2)
}
```

```loom
component SectionGap() { Spacer().frame(height: 12) }
```

In a contract implementation, a design colour with no theme key can be a day|night literal, `"#517C417F|#213040D5"`; the theme's appearance picks the side. Text that arrives as host spans (`Text(spans:)` filled by Swift, such as chat service text) keeps the colour and font the host laid it out with, so draw a plain `Text` from a string parameter when the design needs another ink. Keep the element ids the core screen's tests look up for each mode (`date-glass`, `topic-blur`) even when every mode draws the same flat shape. To see an implementation without the app, call the contracts from a scratch document and render it: `LOOM_SKIN_SOURCE=skins/<id> tools/loom/loom shot scratch.loom --repo . out.png`, with `--dark` for night.

Set `style.sidebar` and `style.folders` to leading or trailing. Preferred sidebar widths range from 240 to 480 points and folder widths from 48 to 160. The host can reduce the requested width as the window shrinks. The optional array `style.settingsOrder` must list general, notifications, privacy, data, sessions, appearance, language, stickers and filters exactly once each. Feature availability still comes from the app.

## Contracts and fallback

Use `loom_skin_read` with a skin and the optional screen id to return the current host contract. For example, request `{"skin":"mint-air","screen":"settings.root"}`. Use the file's replacements map for passive host layouts. Added screen ids belong to the skin.

A replacement is a passive view over host state. Preserve the host state names and types, handler names and arities, emitted event names and arities, and static element ids. A host may declare `meta contractVersion = 2` to change its contract. The default is 1. Replacements cannot emit host events or invoke app functions, so screens with a nonempty `events` map in the contract export retain their built-in implementations. Use components to restyle interactive content. The app checks a replacement against the current document on resolution. A compile failure or mismatch leaves that screen on its built-in implementation.

From each trusted checkout run `tools/loom/loom contracts > contracts.json` and compare the two exports with `python3 -B skins/diff.py old.json new.json`. For local testing of the example use `LOOM_SKIN_SOURCE=skins/tdesktop tools/loom/loom test skins/tdesktop/drawer.loom --repo . --trust user`. Run `python3 -B skins/check.py /tmp/skin-shots` to verify the checked-in packages and render day and night in both directions. The CLI reads trusted project source. Import third-party packages through the app.

## Drawer and permissions

The top-level `slots` map binds chatList.leading or settings to an id in `screens`. Each opens a drawer at the leading edge of the current window. Escape or a click outside closes it. Additional screens stay inside this package. Import `skin` in a new screen to use the following functions.

| Function | Capability |
| --- | --- |
| skin.account() | Subscribe to account ids and display names, current identity, username, premium and status flags, night mode, whether News is available (`news`), the number of unread chats in the other accounts (`unread`) and app version |
| skin.open(destination) | Open profile, news (tab), newsFeed (dialogs sidebar), group, channel, contacts, calls, saved, wallet, settings, the About window (`about`), or the `site` or `changelog` of Telegram Desktop |
| skin.switchAccount(id) | Switch to an account in the current account list |
| skin.night() | Toggle the app appearance |
| skin.status() | Present the native picker at the element with id status; without Premium, the Premium page |
| skin.show(id) | Show another screen from the same package |

Use `Image("skin.avatar")` and `Media("skin.status")` for the current account. Actions require direct user input. The picker owns the status selection. Wallet navigation only opens the home screen. The host grants no message sending, account modification, money transfers, arbitrary navigation, network, filesystem or persistent store access. Skins cannot collect text input. Sign-in, passcode, proxy, recovery, payment, wallet, privacy and other sensitive or locked screens keep their original behavior, and their appearance changes only through the protected components of an official skin. These locks prevent disguising consent, collecting secrets or hiding a transaction. Pairing controls and the skin selector remain outside the design. Press ⌘⌥⇧R to restore Built-in even if a design hides navigation to Appearance.

The official source package travels in the app bundle. Stamped releases verify its detached Ed25519 signature with the same public key used for the loom_macos update channel. The signed payload is the UTF-8 string `Telegram macOS Official Skin v1` followed by a zero byte and the exact package bytes. Imported designs receive the restricted capabilities even if they claim to be official.

## Container geometry

Official skins set integer style tokens for protected chrome. A skin switch replaces the complete token record, so omitting a key restores its document default. The validator in `LoomSkin.swift` defines the accepted ranges. Use points for dimensions, milliseconds for motion and percentages for opacity and parallax.

| Document | Tokens |
|---|---|
| `window.layout` | `windowControlsInset`, `windowControlsX`, `windowControlsY`, `panelControlsX`, `panelControlsY` |
| `qr.motion` | `qrFade` (1–600 ms, default 200 for labels and 250 for images), `qrReveal` (1–1500 ms, default 900) for the background wave |
| Profile cover in `peer.spawn.motion` | `patternScale` (50–150%, default 100) scales the rings and emoji together. `patternFade` (1–600 ms, default 200) controls the opacity transition when the pattern changes. |
| Hosted motion in `chrome.layout` | `focusPulse` (1–1000 ms per direction, default 500), `patternSpawn` (1–1000 ms, default 400) and `handoffFade` (1–600 ms, default 200) set the row focus pulse, profile emoji flight and story avatar return |
| `ai.panel.motion` | `morphFade` (1–600 ms, default 220) caps the crossfade as a floating panel settles into its bubble |
| `chrome.layout` | `navigationBarHeight`, `navigationContentInset`, `navigationCornerRadius`, `navigationDuration`, `pagerDuration` |
| Navigation glass | `navigationGlassShadow`, `navigationGlassBorder` (0 or 1), `navigationGlassTint` (percent) |
| Sheet controls | `modalBorderOpacity`, `modalCancelOpacity`, `modalHighlightOpacity` |
| Sheet morph | `modalMorphCornerRadius`, `modalSourceCoverage` (percent), `modalFadeFrequency` (radians per second), `modalFadeDamping` (percent of critical damping) |
| `chrome.layout` and `modal.chrome` | `modalHeaderHeight`, `modalFooterHeight`, `modalButtonSize`, `modalCornerRadius`, `modalDimOpacity`, `modalLift`, `modalLiftDuration`, `modalStartOpacity`, `modalStartScale`, `modalResize`, `modalDismiss`, `modalFade`, `modalSpring`, `modalExpand`, `modalReveal` |
| `SplitLayout` | `splitHandleWidth`, `splitContentMinimum`, `splitOverlayInset`, `splitCollapseWidth`, `splitParallax`, `splitSlide`, `splitReplace`, `splitDim` |
| `NavigationLayout` | `navigationDepth` (divisor for the retreat distance), `modalShadowRadius`, `modalShadowOpacity` |
| `chat.history.metrics` | `bubbleEmptySpacerHeight`, `plainEmptySpacerHeight`, `unreadHorizontalInset`, `unreadVerticalInset`, `unreadRadius`, `commentsTextWidthInset`, `commentsRowHeight`, `servicePillVerticalInset`, `historyHeaderFont`, `newThreadTitleFont` |
| Sender information | `userInfoCardWidth`, `userInfoCardHeightInset`, `userInfoRowFooterSpace`, `userInfoSectionInset`, `userInfoAttributeSpacing`, `userInfoRadius`, `userInfoTitleFont`, `userInfoFont` |
| Service messages | `serviceBubbleInset`, `serviceActionInset`, `serviceListInset`, `serviceProfileInset`, `serviceTopicInset`, `serviceListWidth`, `serviceVerticalTopicOffset`, `serviceReactionWidth`, `serviceTextTop`, `serviceWalletOverlap`, `serviceWalletBottom` |
| `chat.history.metrics` | `repliesTopInset`, `repliesBottomInset`, `repliesHorizontalInset`, `repliesMaximumWidth`, `repliesContentHorizontalInset`, `repliesContentVerticalInset`, `repliesCornerRadius`, `newThreadCardWidth`, `newThreadContentInset`, `newThreadRadius` |

For variable-height rows, use a shared Loom function for measurement and drawing. Return the height and frames from the same evaluation and pass the result to the row contract. When the width, text, font or skin changes, measure again before publishing the row to the table. A skin that changes the padding should set the corresponding metric so scrolling and hit testing use the new height.
