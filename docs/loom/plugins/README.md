# Loom plugins

Open **Settings → General → Plugins → Add Plugin**. Search the official repository or paste one of its links. The install sheet shows the verified signer, the publisher’s reason for each permission and Telegram’s explanation of what it allows. Required switches start on and must stay on to install. Optional switches start off. The risk assessment follows your selection. High and critical risk requires typing the confirmation phrase. Telegram rejects undeclared permission use and marks permissions for which the review found no use.

Use the installed plugin’s details to change grants or read its access journal. Revoking a required permission disables the plugin. To resume it, restore the required permission and turn the plugin back on. A newer release goes through review again. Uninstalling removes the plugin’s store, journal, cached package and saved panel positions.

Start with the [template](../../../tools/loom-plugins/template) and give it a unique ID. Add Loom files under `documents/`, optionally add PNG or JPEG images, 3D models or sounds under `assets/` and string tables under `l10n/`, then declare the extensions you want to expose in `plugin.json`.

```sh
swift run --package-path packages/LoomPlugins loom-plugin check tools/loom-plugins/template
swift run --package-path packages/LoomPlugins loom-plugin run tools/loom-plugins/inbox-zero panel
swift run --package-path packages/LoomPlugins loom-plugin shot tools/loom-plugins/chat-insights panel night /tmp/chat-insights.png
swift run --package-path packages/LoomPlugins loom-plugin pack tools/loom-plugins/template /tmp/hello.loomplugin
```

The runner uses an in-memory store and `TelegramReadMockBackend` (`--mode populated|empty|loading|error`, `--locale en|ru`, `--deny <grant>`, `--deny-all`, `--tap <id>`). `shot <package> <entry> <day|night> <png>` captures a document with that fixture. Use `panel-shot`, `settings-shot`, and `consent-shot` to capture the native panel, Settings and install sheet. `drag-bench` sends window position updates at 120 Hz and counts additional layouts of its parent view. The **Plugins** section of the Loom **Demo** gallery also contains the sample plugins. Use [the signing instructions](manifest.md#signing-a-local-developer-package) to install a developer package in Telegram.

## Views and native components

`LoomSandboxViews` in `packages/LoomCompilerXPC` is the one list of views an add-on or a message widget may use. `LoomPluginRuntime.validate`, `LoomWidgetProfile.validate` (in the compiler service and again in the app) and Dictator's guide all read it: `allowedViews(.plugin | .pluginBackground | .widget)` lists the views, `surfaceGuide` describes glass and materials, and `blocked` names every blocked view or modifier with its reason. A document that uses a blocked view is refused with that reason, for example `Media is one of the unsupported views in add-ons: …`.

Add-ons and widgets get the app's native components. `Toggle` is the Telegram switch and `StepSlider` the app's step slider, `.glass(…)` and `.glassGroup(spacing:)` use the app's liquid glass, and `.backdrop(material:)` takes `window`, `light`, `dark`, `ultraDark`, `hudWindow`, `titlebar` or `menu`. The app installs these through `LoomSandboxNatives` at launch. Their state stays in the document: the controls only report the new value. At most 16 views per document may carry glass or a material, and none inside a `for` loop or list. Without the app (tests, `loom-plugin`), the engine paints its own versions.

Still blocked: `Media` (plays account media through the app), `CodeField` (imitates sign-in code entry), `Svg` and vectors, `.shader`, `.rasterize`, `.replicate`, `.onDrop`, markdown and rich text, `.mask(content)`, raw `.backdrop(blur:)` filters, and `Particles` and `.physics` outside message widgets. TextField keeps the engine's field instead of the app's rich input, which loads custom emoji from the account.

## Telegram components

Add-ons and message widgets compile with a subset of the Telegram prelude, so `Screen`, `SectionGap`, `Header`, `Footer`, `Card`, `Row` with `RowIcon`/`RowTitle`/`RowValue`/`RowNext`/`RowCheck`/`RowSwitch`, `SwitchRow`, `LinkRow`, `ActionRow`, `SelectorRow`, `InputRow`, `SegmentRow`, `PeerRow`, `TextButton`, `ImageButton`, `GlassButton`, `ModalWideButton`, `LoadingState`, `EmptyState` and a few more work without imports. `LoomAddonPrelude` in `packages/LoomTelegram` lists them. The compiler service takes their source from the bundled `prelude.loom`, never from the package, and adds it to every add-on and widget compile, with markdown links, `Media` lines and app strings removed. The validators then check the expanded document, so a component can't bring in a blocked view. A component the add-on declares under the same name replaces the built-in one.

- Taps: rows emit `open(id)`, `toggle(id)`, `select(id[, value])`, `input(id, text)` and so on, and the add-on's handler of the same name runs (`on open(id) { … }`). An event without a handler does nothing.
- Icons: `LoomPluginRuntime.sandboxedTheme` lets add-ons draw only the theme icons in `LoomAddonPrelude.icons` (`next`, `check`, `icon.emptySearch`, the settings icons, …). Every other name falls back to SF Symbols. Message widgets draw SF Symbols only.
- Dictator reads the rules, tables and snippets in `addon_capabilities` topic `design` (`LoomDesignGuide.addons`, derived from `design.md`). `AddonPreludeTests` compiles and validates every snippet as an add-on.

## Production sample plugins

All 10 samples ship as `.loom` source only (no `.loomb`), run at `.user` trust with consent-gated permissions, include `en` + `ru` localization and bundled icon assets, and have Day/Night screenshots under [`screenshots/`](screenshots/).

| # | Sample | Extension points | Capabilities exercised |
| --- | --- | --- | --- |
| 1 | [Inbox Zero](../../../tools/loom-plugins/inbox-zero) | `floatingPanel`, `chatHeader`, `settings`, `link` | `messages.unseenReplies` + mentions, narrow `messages.markRead` confirmed writes, `plugin.openChat`, host `peer:` avatars, `on readError` |
| 2 | [Chat Insights](../../../tools/loom-plugins/chat-insights) | `sidePanel`, `chatHeader`, `chatMenu` | Native `Chart` (stacked bars & local-timezone `time.dateParts` hourly histogram), `PieChart`, host `peer:` avatars, module `export type`/`enum` |
| 3 | [Smart Search](../../../tools/loom-plugins/smart-search) | `sidePanel`, `chatMenu`, `command` (`/smartfind`) | Debounced `SearchField`, scoped `telegram.search.count`, async one-shot fan-out count refresh, `plugin.openChat`, record spread |
| 4 | [Translate & Summarize](../../../tools/loom-plugins/translate-summarize) | `messageMenu`, `sidePanel`, `settings` | On-demand `await telegram.messages.translate` / `summarize` (6/min AI limit), `openPanel` payload handoff, `plugin.copyText`, `Enum.allCases` |
| 5 | [Quick Replies](../../../tools/loom-plugins/quick-replies) | `sidePanel`, `chatInputAccessory`, `chatHeader`, `command` (`/qr`) | Composer `chatInputAccessory` strip (`<= 64` elements), narrow `drafts.write` confirmed draft save, `regexFindAll` variable extraction |
| 6 | [Focus Mode](../../../tools/loom-plugins/focus-mode) | `floatingPanel`, `chatMenu`, `settings`, `timer`, `newMessage` | Local `time.dateParts` schedule, `chats.mute.scheduled` host policy sheet (`authorizeMuteSchedule`), confirmed per-chat mute and unmute, micro-batched `newMessage` |
| 7 | [Reminders](../../../tools/loom-plugins/reminders) | `messageMenu`, `floatingPanel`, `widget` (`compact`), `timer` | Host `plugin.scheduleNotification` / `cancelNotification`, compact widget with `openPanel` payload deep link, `plugin.openChat`, record spread |
| 8 | [Link Collector](../../../tools/loom-plugins/link-collector) | `floatingPanel`, `sidePanel`, `chatMenu`, `newMessage` | Structured `msg.entities` + `msg.webPage` + `regexExtract`, micro-batched `input.messageIds` async capture, confirmed `plugin.openURL`, `plugin.openChat` |
| 9 | [Gift & Stars Tracker](../../../tools/loom-plugins/gift-stars-tracker) | `floatingPanel`, `widget` (`medium`), `timer` | Live `stars.balance`, `stars.transactions` ledger tab, gift pricing/supply (`stars`, `convertStars`, `soldOut`), `parseInt`, medium widget deep links |
| 10 | [Read-Later](../../../tools/loom-plugins/read-later) | `messageMenu`, `sidePanel`, `chatListBadge`, `command`, `link` | Tagged reading queue synced via `store`, dynamic `plugin.setBadge`, `plugin.openChat`, record spread & module type exports |

## Minimal examples

| Sample | What to try |
| --- | --- |
| [Phrasebook](../../../tools/loom-plugins/translator) | Open a message context menu and select **Translate with Phrasebook**. It translates a few built-in French phrases locally. |
| [Chat Stats](../../../tools/loom-plugins/chat-stats) | Open a chat and choose **Stats**. The panel charts incoming and outgoing messages. Try pinning it or dragging it onto the chat's trailing edge. |
| [Quick Notes](../../../tools/loom-plugins/quick-notes) | Open **Quick Notes** from a chat menu, type a note and save it. Dock and undock the same document. The note survives reopening. Click **Open as Page** to push the note into the main navigation, or **Preview** to show it in a plugin window. Both carry the orange **Plugin · Quick Notes** badge. |

The AI Assistant can build and preview plugin drafts. Installing a draft requires a signature accepted by the same installer. See [building UI from plain words](../../../tools/agent-harness/docs/building-ui.md).

[Manifest reference](manifest.md) · [Extension points](extension-points.md) · [Permissions](permissions.md) · [Runtime isolation](isolation.md) · [Cloud store design (P-13)](cloud-store-design.md) · [Platform gaps & proposals](gaps.md)
