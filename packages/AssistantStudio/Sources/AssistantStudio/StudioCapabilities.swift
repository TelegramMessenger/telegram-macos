import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomPlugins
import LoomTelegram
import LoomTelegramAddons
import LoomTelegramAPI

public enum StudioCapabilities {
    public static let topics = ["overview", "points", "permissions", "telegram", "images", "libraries", "views", "design", "language", "tests", "examples", "screens", "limits"]

    struct Point {
        let point: LoomPluginPoint
        let place: String
        let context: String
        let asks: String
    }

    struct PlatformRule {
        let name: String
        let covers: [String]
        let summary: String
    }

    static let points: [Point] = [
        Point(point: .floatingPanel, place: "A floating window the user can pin, resize, snap or dock beside a chat. Opened from the chat menu or with plugin.openPanel(entry).", context: "peerId when opened from a chat", asks: "\"a panel that shows…\", \"a window with…\", dashboards"),
        Point(point: .sidePanel, place: "A panel docked at the right/trailing edge beside the selected chat, opened from the chat menu.", context: "peerId", asks: "\"next to the chat show…\", \"put it on the right\", \"can it be on the right?\", per-chat tools"),
        Point(point: .messageMenu, place: "An item in a message's context menu; opens its document for that message.", context: "peerId, messageId", asks: "\"a button on messages that translates/summarizes/explains/saves/reacts…\""),
        Point(point: .chatMenu, place: "An item in the chat or chat-list context menu.", context: "peerId", asks: "\"in the chat menu add…\""),
        Point(point: .chatHeader, place: "Up to two buttons in a chat's header.", context: "peerId", asks: "\"a button at the top of the chat\""),
        Point(point: .chatInputAccessory, place: "A compact strip (max 44 pt, <= 64 live elements) directly above the chat composer.", context: "peerId, inputPrefix", asks: "\"quick reply chips above the input bar\""),
        Point(point: .chatListBadge, place: "A short label (24 characters max title) on chat-list rows, with an action in the chat menu.", context: "peerId when opened", asks: "\"mark chats that…\", \"tag work chats\""),
        Point(point: .widget, place: "A card in the app's widget carousel (size: compact or medium).", context: "peerId if the host supplies one, widgetSize", asks: "\"a widget with…\""),
        Point(point: .message, place: "A live card or game inside the assistant's chat message, shown with send_widget name assistant.<name> and updated by sending again. Runs in the sandboxed game profile without permissions: format, text, time, motion, p2d and g3d only, procedural art, paused off screen. The message has an Install button that opens the install sheet.", context: "none", asks: "\"play a game here\", \"make a calculator in the chat\", \"show it right in the chat\""),
        Point(point: .page, place: "A full page that replaces the chat area in the main window, with Back, under an app-drawn orange Plugin badge; for full-screen content such as games. Opened from the chat menu or with plugin.openPage(entry, payload) on a click in a panel, side panel or widget. Needs ui.page.", context: "peerId when opened from a chat, payload", asks: "\"open it as a full page\", \"a screen with…\""),
        Point(point: .modal, place: "One plugin window centred over Telegram under an app-drawn orange Plugin badge. Opened from the chat menu or with plugin.openModal(entry) on a click. Needs ui.modal.", context: "peerId when opened from a chat, payload", asks: "\"a popup with…\", \"show it in a window\""),
        Point(point: .overlay, place: "Effects drawn over a Telegram area without changing it: snow, confetti, glow, something running across the screen. Set \"target\": window (the whole main window), leftColumn (the chat list side), rightColumn (whatever is open on the right), chatList, chat, profile or screen:<screen id> (screen:audio.profileplayer is the music player). Transparent; clicks pass through except on small painted views with .onTap or .onDrag; installs and updates show at once, never ask to reopen a screen. A click can open a message with plugin.openChat(peerId, messageId); plugin.remember(key, value) and plugin.recall(key, fallback) keep a dragged position. To react to events, a background entry of the same add-on (newMessage, reaction, call) calls plugin.overlay(name, payload) and the overlay handles on overlay(name, payload); animate with .keyframes(x: [...], y: [...], duration:, restart: counter). Needs ui.overlay.", context: "target, screen, peerId (chat, profile), payload (screen data, needs messages.read), on overlay(name, payload) signals", asks: "\"snow in the music player\", \"confetti over the chat\", seasonal effects, \"something runs across the window when a message arrives\""),
        Point(point: .settings, place: "A page under the add-on in Settings → Loom Plugins.", context: "none", asks: "\"a settings page where I can set…\""),
        Point(point: .command, place: "/trigger arguments typed in a regular chat with a person or group.", context: "name, arguments, peerId", asks: "\"when I type /todo…\""),
        Point(point: .link, place: "tg://plugin?id=<id>&route=<trigger>&payload=… links, after the user confirms.", context: "route, payload", asks: "links that open a tool"),
        Point(point: .timer, place: "Runs in the background on a schedule, every 60–86,400 seconds while the account is open; no view.", context: "none; must implement on invoke(input)", asks: "\"every hour check…\", \"remind me…\", automations"),
        Point(point: .newMessage, place: "Runs in the background for incoming notification messages (needs messages.read).", context: "peerId, messageId, event", asks: "\"when someone writes… notify me\""),
        Point(point: .messageDelete, place: "Runs in the background for deletions with a known chat (needs messages.read).", context: "peerId, event", asks: "message deletions"),
        Point(point: .reaction, place: "Runs in the background for reaction notifications (needs messages.read).", context: "peerId, messageId, event", asks: "message reactions"),
        Point(point: .call, place: "Runs in the background for incoming calls (needs calls.read).", context: "event", asks: "incoming calls")
    ]

    static var describedPoints: [Point] {
        var out = points
        for point in LoomPluginPoint.allCases where !point.background && !points.contains(where: { $0.point == point }) {
            var place = "A foreground \(point.rawValue) place declared in plugin.json extensions."
            if let permission = point.surfacePermission { place += " Needs \(permission)." }
            out.append(Point(point: point, place: place, context: "peerId when opened from a chat", asks: ""))
        }
        return out
    }

    static var permissionRows: [(String, String)] {
        var rows = Set(TelegramReadSource.allCases.map { $0.permission.rawValue }).sorted().map { ($0, "Read \($0.replacingOccurrences(of: ".read", with: "")) data through telegram.* functions marked with it.") }
        for permission in TelegramWritePermission.all.sorted(by: { $0.rawValue < $1.rawValue }) {
            rows.append((permission.rawValue, "Propose changes through the matching telegram.write.* functions. Telegram asks the user to approve each proposal."))
        }
        rows.append(("store", "Private key-value storage for this add-on (import store) that persists between sessions: notes, settings, counters."))
        rows.append(("network:<host>", "HTTPS GET to this exact lowercase DNS host."))
        rows.append(("assets.3d", "Render bundled USDZ or OBJ models in foreground Scene3D views. Declare a publisher reason and provide verified asset or package hashes."))
        rows.append(("notifications", "plugin.notify(text) shows a short notice attributed to the add-on (at most every 30 s)."))
        rows.append((LoomPluginManifest.overlayPermission, "Draw overlay entries over their target screen or window. Clicks pass through to the screen below."))
        return rows
    }

    static func kindName(_ kind: TelegramReadParameter.Kind) -> String {
        "\(kind)"
    }

    static func signature(_ source: TelegramReadSource) -> String {
        let params = source.parameters.map { parameter -> String in
            var text = parameter.name + ": " + kindName(parameter.kind)
            if parameter.nullable { text += "?" }
            if parameter.omittable { text = "[" + text + "]" }
            return text
        }
        return source.rawValue + "(" + params.joined(separator: ", ") + ")"
    }

    static func writeSignature(_ operation: TelegramWriteOperation) -> String {
        let params = operation.parameters.map { parameter -> String in
            var text = parameter.name + ": " + kindName(parameter.kind)
            if parameter.nullable { text += "?" }
            if parameter.omittable { text = "[" + text + "]" }
            return text
        }
        return operation.rawValue + "(" + params.joined(separator: ", ") + ")"
    }

    public static func text(_ topic: String) -> String? {
        switch topic {
        case "overview": return overview
        case "points": return pointsText
        case "permissions": return permissionsText
        case "telegram": return telegramText
        case "images": return imagesText
        case "libraries": return LoomDocs.librariesReference(LoomPluginLibraries.declarations())
        case "views": return viewsText
        case "design": return designText
        case "language": return LoomDocs.languageReference + "\n\n" + addonLanguageNotes
        case "tests": return testsText
        case "examples": return examplesText
        case "screens": return screensText
        case "limits": return limitsText
        default: return nil
        }
    }

    static func writePermissions(_ operation: TelegramWriteOperation) -> String {
        if operation == .undo { return "grant used for the original write" }
        return operation.acceptedPermissions.map(\.rawValue).sorted().joined(separator: " or ")
    }

    static let platformRules: [PlatformRule] = [
        PlatformRule(name: "builtInScreens",
                     covers: ["smaller chat list", "compact chat list", "dense", "row height", "font size", "redesign", "spacing"],
                     summary: "Add-ons can't change the layout of Telegram's own screens (chat list rows, fonts, spacing); they add panels, buttons, badges and widgets through extension points. Built-in screens change with loom_read_screen and loom_write_screen."),
        PlatformRule(name: "backgroundWrites",
                     covers: ["auto send", "auto reply", "automatic reply", "background send"],
                     summary: "Background entries (timer, newMessage, messageDelete, reaction, call) can't call telegram.write.*; every write needs a foreground button and the user's approval in Telegram. Pair a watcher notice with a foreground reply button.")
    ]

    public static func search(_ query: String) -> [String: Any] {
        StudioLookup.reply(query)
    }

    static let overview = """
    # What the assistant can build in Telegram

    Plain-language requests (in any language) become small add-ons that run inside Telegram: panels, side panels docked on the right, buttons on messages, chat menu items, chat header buttons, chat-list badges, widgets, settings pages, effects drawn over screens (snow, confetti, glow), slash commands, links and background automations. Each add-on is a source-only package (plugin.json plus Loom documents) that Telegram compiles in a sandboxed compiler, runs with only the permissions the user grants, and lists under Settings → Loom Plugins as "Made by Dictator".

    Never use the words Loom, .loom, plugin, manifest, plugin.json, document or extension point, or their translations in the user's language, with the user unless they ask how it works. Say "panel", "button", "widget", "automation", "page", in the user's language.

    ## Loop for every request
    1. Understand from half a word: call addon_capabilities with query set to the user's request translated into English to find extension points, telegram.* reads/writes, permissions, lifecycle actions or limitations. Ask one short clarifying question in the user's language ONLY when the request is genuinely ambiguous (e.g. "make it nicer", "add a button", "set up reminders" with no target) and change nothing until they answer. Otherwise pick sensible defaults and say in one line what you chose.
    2. Start or follow up: addon_new with the closest kind gives a working package with a test (Russian/non-ASCII names generate clean IDs automatically). For follow-ups that tweak, restyle ("darker"), move ("put it on the right" → sidePanel), inspect ("why is it empty?"), switch off, remove or undo something you made before, start with addon_list and addon_read / addon_inspect / addon_history.
    3. Build: read addon_capabilities topic design first, then addon_write documents/main.loom, plugin.json, optional l10n/<lang>.json and tests/main.test.loom (+ tests/main.mock.json for data). Build views from Telegram's components (Screen, Card, Header, Footer, Row, SwitchRow, LinkRow, PeerRow, EmptyState…) so the add-on looks and animates like Telegram from the first version.
    4. Self-test: addon_check until it compiles and passes validation, addon_test until every test and the smoke run pass, addon_preview to inspect PNG, texts and tree (check theme: "night" too).
    5. Apply: addon_apply with a one-line summary in the user's language. Telegram shows the install sheet. After installation, use the returned places to tell the user where to find each item in their language. They can also choose Show in Settings on the installation notice.
    6. Report in one or two plain lines what appeared and where to find it. If the user declined, say so and stop.
    7. Undo & lifecycle: addon_rollback (one step back, or to a version from addon_history, or restore a removed add-on); addon_set_enabled to switch off/on; addon_remove to delete (history stays); addon_request_permission only if the user asks to reconsider a declined grant.

    ## Kinds (addon_new kind)
    \(StudioTemplates.kinds.map { "- \($0.kind): \($0.summary)" }.joined(separator: "\n"))

    ## Rules
    - Add-ons read Telegram data through telegram.* functions with declared and granted read permissions. A foreground add-on can propose supported writes with await telegram.write.* and the matching grant. Put the proposal behind a button the user can choose. Telegram's app-owned sheet shows the target and content and requires the user's approval for every write, including undo. Install consent, plugin.confirm, and the user's chat request do not approve individual writes. Never click, simulate, or approve a sheet for the user.
    - Ask only for permissions the add-on really uses; every call to telegram.*, store.*, network.* or plugin.notify needs its permission declared or addon_check refuses it.
    - A background entry and an overlay in the same add-on work together: the handler calls plugin.overlay(name, payload) and the overlay handles on overlay(name, payload), for example to replay a .keyframes animation when a message arrives.
    - Background kinds (timer, newMessage, messageDelete, reaction, call) must implement on invoke(input) and finish within 3 s. They cannot open panels, use network.get, request permissions or call telegram.write.*; addon_check rejects background writes.
    - A message entry (bubble starter) is a source-only package shown live in the assistant chat: keep simple things in one document and split games and complex tools into documents/*.loom modules imported with import name from "./file.loom". Its documents use only the game profile and no permissions. Send it with send_widget name assistant.<name>, never by pasting source.
    - Decorative or seasonal effects over an existing screen (snow, confetti, sparks, glow) are an overlay add-on (kind overlay) drawn with Particles, the built-in shaders and animations. Never rewrite the screen for them and never draw emoji or text glyphs in a loop as particles.
    - A short effect inside an add-on page, panel or tab right after a click, key or command (cards falling with real physics, a burst of confetti on done) uses Physics { … } with .body and p2d.burst, or Particles(…, duration:), as a one-shot run of at most 2 s; see Views an add-on may use.
    - Keep views reasonable: at most \(LoomPluginBudget.initial.nodes) nodes per document, \(LoomPluginLimits.liveElements) live elements, List in a ScrollView for long collections, slice() long data. The chart starter uses Rectangle bars. PieChart and Chart are also supported.
    - The id is assistant.<name>; author is set to Dictator; the version is managed by addon_apply.
    - When something isn't available (built-in screen layout changes, wallets/TON/payments, secret chats, phone numbers, background auto-sending), say so plainly and offer the closest real alternative (a compact custom panel, Stars balance widget, foreground quick-reply button with confirmation).
    """

    static var pointsText: String {
        var out = "# Where an add-on can appear\n\n| point | where | context fields | typical request |\n|---|---|---|---|\n"
        for point in describedPoints { out += "| \(point.point.rawValue) | \(point.place) | \(point.context) | \(point.asks) |\n" }
        out += """

        Declare each place in plugin.json "extensions": {"point", "id", "document", "title"}; command and link need a lowercase ASCII "trigger", timer needs "interval" (seconds), overlay needs "target" ("window", "leftColumn", "rightColumn", "chatList", "chat", "profile" or "screen:<screen id>"). In the document declare `state context = [:]` and read context.peerId, context.messageId and so on; the host also calls `on invoke(input)` with the same record. Peer ids look like peer:2:42 and message ids like message:2:42:0:7; pass them back to telegram.* unchanged.
        Overlays are transparent: only what the document draws shows, clicks, scrolling, keys and VoiceOver go to the view below, and Telegram pauses them while the window is hidden and hides them with Reduce Motion. \(LoomPluginOverlayProfile.interactionGuide) Overlay targets (the entry's "target"):
        \(LoomPluginOverlayTarget.documented.map { "- \($0.target): \($0.covers)." }.joined(separator: "\n"))
        The fixture sandbox also supports messageEdit, readState, typing, chatListChange and storyPosted background points. The app supplies selected-peer typing, read counters and stories through foreground telegram.events.* sources, along with visible chat-list changes.
        """
        return out
    }

    static var permissionsText: String {
        var out = "# Permissions (plugin.json \"permissions\": [{\"id\", \"required\", \"reason\"}])\n\n| id | allows |\n|---|---|\n"
        for (id, reason) in permissionRows { out += "| \(id) | \(reason) |\n" }
        out += """

        Each entry needs a required Boolean and a non-empty reason. Use required: true for permissions the plugin needs to function. These start on and the user must keep them on to install. Optional permissions start off. Give each network:<host> and links:<destination> its own reason. Localize reasons with Permission.<id> in l10n/<locale>.json. A declined optional permission leaves the add-on running without it, so design an empty state ("Allow access to see your chats") with a button that calls `await plugin.request("chats.read")` from a foreground action. If the user asks to reconsider a declined grant, addon_request_permission opens a request in Telegram. Nobody but the user grants permissions.
        The host passes context.peerId for the visible peer in the current invocation only after the user grants chats.read or messages.read. messages.read is required for context.messageId and for newMessage, messageDelete and reaction handlers. A context ID supplies an argument, and each read still requires its own grant. Hidden and Secret Chats are excluded.
        """
        return out
    }

    static var recordsText: String {
        let samples: [(String, Value)] = [
            ("peer", TelegramReadRecords.peer(id: .null, kind: "", title: "")),
            ("chat row", TelegramReadRecords.chat(id: .null, peerId: .null, peer: .null, title: nil, lastMessageTimestamp: nil, unreadCount: 0, isUnread: false, isMuted: false)),
            ("message", TelegramReadRecords.message(id: .null, peerId: .null, text: "", timestamp: 0, isIncoming: false)),
            ("media", TelegramReadRecords.media(kind: "", id: .null, resourceId: nil, image: nil)),
        ]
        return samples.map { name, value in
            guard case let .record(fields) = value else { return name }
            return name + " {" + fields.dictionary.keys.sorted().joined(separator: ", ") + "}"
        }.joined(separator: "; ")
    }

    static var peerIdFields: [String] {
        var fields: [String] = []
        for name in ["Peer", "Chat", "Message"] {
            guard let record = TelegramAPICatalog.record(named: name) else { continue }
            for field in record.fields where field.type == "PeerID" { fields.append(name + "." + field.name) }
            for field in record.fields where field.type == "Peer" { fields.append(name + "." + field.name + ".id") }
        }
        return fields
    }

    static var imagesSummary: String {
        var lines: [String] = []
        for form in LoomPluginImageHandle.forms {
            let carried = form.name == "avatar" ? form.carriedBy + " (" + peerIdFields.joined(separator: ", ") + ")" : form.carriedBy
            lines.append("Image(\(form.handle)) shows \(form.shows); take it from \(carried); needs \(form.anyOf.joined(separator: " or ")).")
        }
        lines.append("Telegram images arrive at most \(LoomPluginImageHandle.maxPixelSize) px: size with .frame(width:, height:), round with .cornerRadius.")
        let formats = LoomPluginAssetImages.formats.joined(separator: "/")
        lines.append("Bundled: Image(\"name.png\") shows assets/name.png from the package (\(formats), up to \(LoomPluginAssetImages.maxBytes / 1024) KB and \(LoomPluginAssetImages.maxPixelSize) px; \(LoomPluginAssetImages.maxTotalPixels / (1024 * 1024)) MP decoded per view).")
        lines.append("No image yet for \(LoomPluginImageHandle.missing): show their kind, title or mimeType as text.")
        return lines.joined(separator: " ")
    }

    static var imagesText: String {
        var out = "## Images\n\n| Image(handle) | shows | take it from | needs one of |\n|---|---|---|---|\n"
        for form in LoomPluginImageHandle.forms {
            let carried = form.name == "avatar" ? form.carriedBy + ": " + peerIdFields.joined(separator: ", ") : form.carriedBy
            out += "| `Image(\(form.handle))` | \(form.shows) | \(carried) | \(form.anyOf.joined(separator: ", ")) |\n"
        }
        let formats = LoomPluginAssetImages.formats.joined(separator: ", ")
        out += "| `Image(\"name.png\")` | assets/name.png bundled in the package | \(formats), up to \(LoomPluginAssetImages.maxBytes / 1024) KB and \(LoomPluginAssetImages.maxPixelSize) px | none |\n\n"
        out += "Telegram images arrive at most \(LoomPluginImageHandle.maxPixelSize) px and all images in a view decode to at most \(LoomPluginAssetImages.maxTotalPixels / (1024 * 1024)) MP. Size them with .frame(width:, height:) and round avatars with .cornerRadius. A handle the add-on may not see, or one without its permission, draws nothing. There is no image yet for \(LoomPluginImageHandle.missing); show their kind, title or mimeType as text.\n\n"
        return out
    }

    static var telegramText: String {
        var out = "# Telegram data (import telegram)\n\nUse as a live source: `state chats = nil from telegram.chats.list(folder: \"root\", count: 30)`. Results re-arrive when data changes. Arguments in [] can be omitted; ? accepts nil. Records: \(recordsText); chat list {items, hasEarlier, hasLater, isLoading}; messages.search {messages, totalCount, isComplete}; folder {id, title, emoticon} (use telegram.chats.folderChats to read chats in a custom folder). Counts are 1–200, folder is \"root\" or \"archive\".\n\n"
        out += imagesText
        let grouped = Dictionary(grouping: TelegramReadSource.allCases, by: { $0.permission.rawValue })
        for permission in grouped.keys.sorted() {
            out += "## \(permission)\n\n"
            for source in grouped[permission]!.sorted(by: { $0.rawValue < $1.rawValue }) {
                out += "- `\(signature(source))` — \(source.summary)\n"
            }
            out += "\n"
        }
        out += "## Confirmed writes\n\nUse await from a user-triggered foreground action with the matching granted permission. Every proposal requires the user's approval in Telegram's app-owned write sheet. The app currently declines forwarding because it cannot verify the exact preview.\n\n"
        for operation in TelegramWriteOperation.allCases {
            out += "- `\(operation.rawValue)` — \(operation.title) (\(writePermissions(operation))).\n"
        }
        out += "\nPayments, wallets, phone numbers and secret chats are unavailable to add-ons.\n"
        return out
    }

    static var allowedViews: [String] { LoomPluginRuntime.allowedViews }

    static var designText: String {
        if let addons = LoomDesignGuide.addons { return addons }
        let names = LoomAddonPrelude.components.joined(separator: ", ")
        return "# Telegram look for add-ons\n\nBuild views from Telegram's components: \(names)."
    }

    static var viewsText: String {
        """
        # Views an add-on may use

        \(allowedViews.joined(separator: ", ")), plus `if`, `for item in list key item.id`, components you declare in the same file and Telegram's components (topic design): \(LoomAddonPrelude.components.joined(separator: ", ")). \(LoomSandboxViews.surfaceGuide) \(LoomSandboxViews.effectsGuide) Not allowed in add-ons: \(LoomSandboxViews.notAllowed(.plugin)); no timers in background entries.

        Screen overlays (point overlay) use \(LoomSandboxViews.allowedViews(.overlay).joined(separator: ", ")), plus if and components. They are the only add-on views with continuous Particles, the built-in shaders (.shader("name", …, animated: true) or MetalView("name") with \(LoomShaderCode.curated.sorted().joined(separator: ", "))) and their GPU time budget; animations, keyframes and timers work as usual. \(LoomPluginOverlayProfile.guide) Not allowed in overlays: \(LoomSandboxViews.notAllowed(.overlay)).

        Common modifiers: .padding(n | h:v:), .frame(width:height:), .fillWidth(), .fillHeight(), .grow(n), .font(size:weight:), .color(token | "#RRGGBB"), .background(token | "#hex"), .cornerRadius(n), .lineLimit(n), .opacity(x), .disabled(bool), .id("name"), .onTap { … }. Theme tokens: background, surface, highlight, text, secondary, muted, accent, accentText. Use .id on everything a test taps or reads.

        \(LoomDocs.reference(prelude: nil, components: nil, host: LoomDocs.HostVocabulary()))
        """
    }

    static let addonLanguageNotes = """
    ## Notes for add-ons
    - Files start with `import telegram`, `import store`, `import plugin`, `import network` as needed.
    - `state x = default from source(...)` binds a live source; `on change(name)` runs when a source slot changes.
    - Buttons call handlers with emit("name", args…); declare `on name(args) { … }`.
    - `let res = await telegram.write.sendText(peerId, text)` proposes a foreground write inside `try { … } catch err { … }` (needs messages.write); `res.undoToken` can be passed to `await telegram.write.undo(token)` when present. Both proposals require user approval in Telegram.
    - `let ok = await plugin.request("messages.read")` asks the user for a declared permission (foreground only).
    - `store.set(key, value)`, `state saved = "" from store.watch(key, "")` keep data between sessions (needs store).
    - `await network.get(url)` returns text from an allowed host (needs a network:<host> permission).
    - `plugin.notify(text)` (needs notifications), `plugin.openPanel(entryId)` opens a declared panel.
    - `plugin.remember(key, value)` keeps a small value without asking (up to \(LoomPluginLimits.rememberedKeys) keys of \(LoomPluginLimits.rememberedValueBytes) bytes, for example a dragged position) and `state pos = … from plugin.recall(key, fallback)` reads it live after a relaunch.
    - `plugin.overlay(name, payload)` signals this add-on's open overlays, also from background handlers; the overlay declares `on overlay(name, payload) { … }`.
    - Localize with l10n("Key") and l10n/en.json, l10n/<lang>.json when the user writes in another language.
    - Games (input capture): the player clicks the game to focus it, then keys reach `on key(code, down)` and Esc gives control back (the game still gets `on key("escape")`). For mouse look put `.onLook { yaw = yaw + dx * 0.2 }` on the game view: that click also locks the pointer, `locked` says whether it is captured, and scrolls or pinches over a focused game go to its onScroll, onSwipe, onMagnify and onRotate instead of the chat. Telegram shows "Press Esc to exit" by itself; don't draw your own.
    """

    static let testsText = """
    # Tests (tests/<document>.test.loom, optional tests/<document>.mock.json)

    ```loom
    test "shows mentions from work chats" {
        expect(element("title").text == "Mentions")
        expectCall("telegram.messages.search", args: [nil, "@you", 20])
        tap("refresh")
        expect(state("count") == 2)
    }
    ```
    Commands: tap("id"), type("id", "text"), set(slot: value), handle("name", args: [...]), scroll(dy, id: "list"), advance(ms), expect(condition), expectCall("library.fn", args: [...], count: n), expectEvent("name"). element("id") has exists, visible, disabled, text, frame. state("slot") reads a state slot.

    The mock file scripts library results; telegram reads and confirmed writes have no live account in tests:
    ```json
    {"state": {"context": {"point": "floatingPanel", "peerId": "peer:2:42"}},
     "libraries": {"telegram.messages.search": {"value": [{"id": "message:2:42:0:5", "peerId": "peer:2:42", "text": "@you review?", "timestamp": 1795212000, "isIncoming": true}]}},
     "scenarios": {"empty": {"libraries": {"telegram.messages.search": {"value": []}}}}}
    ```
    A test can start with scenario("empty"). context is filled in for you when the mock file doesn't set it. addon_test also opens every entry point once with a built-in sample account (chats Design Team and Backend in a Work folder, Anna, Mom, Rust News; messages with @you mentions) and reports budget or latency failures.
    """

    static var examplesText: String {
        var out = "# Starters (addon_new kind)\n\n"
        for template in StudioTemplates.kinds {
            out += "## \(template.kind)\n\n\(template.summary)\n\n```loom\n\(template.document("Example").trimmingCharacters(in: .whitespacesAndNewlines))\n```\n\n"
        }
        return out
    }

    static let screensText = """
    # Screen changes
    Built-in Telegram screens cannot be edited directly by add-ons. The assistant builds through Telegram's extension points, such as floating panels, side panels, badges, header/menu buttons and widgets. See topic points for the available places.

    For decorative or seasonal effects over a screen (snow, confetti, glow, sparks, particles), build an overlay add-on (addon_new kind overlay) with "target": "screen:<screen id>" instead of changing the screen. The screen keeps working as before: the overlay is drawn above it, transparent except for what it draws, and clicks pass through. It appears and updates live on a screen that is already open; never ask the user to reopen it. Use Particles or the built-in shaders, not emoji or text glyphs in loops.
    """

    static let limitsText = """
    # Limits
    - Package: up to \(LoomPluginLimits.documents) documents, \(LoomPluginLimits.extensions) extensions, 128 files, 64 KB per source; drafts hold 96 files and 1 MB.
    - Document: \(LoomPluginBudget.initial.nodes) view nodes, \(LoomPluginBudget.initial.expressions) expressions, \(LoomPluginBudget.initial.actions) actions, \(LoomPluginBudget.initial.sources) sources, \(LoomPluginBudget.initial.stateSlots) state slots, \(LoomPluginBudget.initial.documentBytes / 1024) KB compiled; \(LoomPluginLimits.liveElements) live elements and \(LoomPluginLimits.stateBytes / (1024 * 1024)) MB of state in memory at run time.
    - Foreground: \(LoomPluginLimits.slowUpdatesInARow) updates over \(Int(LoomPluginLimits.slowUpdateMilliseconds)) ms in a row or one over \(Int(LoomPluginLimits.maxUpdateMilliseconds)) ms stops the add-on (it is disabled with a notice). Background: 3 s per run, 50 ms per turn, one run at a time.
    - Reads: 4 at a time per view, \(LoomPluginLimits.telegramResponseBytes / (1024 * 1024)) MB per result; a larger result is skipped with a notice (the add-on keeps running), so page long lists with count and cursor: every paged read returns items and nextCursor (nil on the last page); keep `state cursor = nil` and `state rows = []`, append page.items to rows in `on change(name)`, and put `.loadMore(id: \"rows\", hasMore: page.nextCursor != nil, token: count(rows))` on the ScrollView with `on loadMore(id) { cursor = page.nextCursor }`. Unread messages come from telegram.messages.unread, not from filtering recent messages. Images: \(LoomPluginLimits.hostImagePixelDimension) px per Telegram image, \(LoomPluginLimits.imagePixelsPerView / (1024 * 1024)) MP per view. Network: HTTPS GET, 128 KB, exact hosts only.
    - Overlays: \(LoomPluginLimits.overlayEntries) per add-on, \(LoomPluginLimits.overlaysPerTarget) per target, \(LoomPluginLimits.overlayLiveElements) live elements, \(LoomPluginLimits.overlayEmitters) particle emitters and \(LoomPluginLimits.overlayParticles) live particles per document, \(LoomPluginLimits.overlayShaders) shaded views, \(LoomPluginLimits.overlayScenes) Scene3D.
    - At most 32 add-ons installed and 32 drafts; addon_apply at most 20 times an hour.
    """
}
