import Foundation

public struct StudioTemplate {
    public let kind: String
    public let summary: String
    let entries: [[String: Any]]
    let permissions: [(String, String)]
    let source: String
    let test: String
    let mock: [String: Any]?
    var modules: [String: String] = [:]

    func document(_ title: String) -> String {
        source.replacingOccurrences(of: "{{TITLE}}", with: title.replacingOccurrences(of: "\"", with: "'"))
    }

    func files(id: String, name: String, title: String) -> [String: String] {
        let manifest: [String: Any] = [
            "format": 1, "id": id, "name": name, "version": "1.0.0", "author": StudioTemplates.author,
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"],
            "permissions": permissions.map { ["id": $0.0, "required": !["notifications", "drafts.write"].contains($0.0), "reason": $0.1] },
            "extensions": entries.map { entry in
                entry.mapValues { value -> Any in
                    guard let text = value as? String else { return value }
                    return text.replacingOccurrences(of: "{{TITLE}}", with: String(title.prefix(entry["point"] as? String == "chatListBadge" ? 24 : 80)))
                }
            }
        ]
        var out: [String: String] = [
            "plugin.json": String(decoding: StudioJSON.data(manifest), as: UTF8.self),
            "documents/main.loom": document(title),
            "tests/main.test.loom": test.replacingOccurrences(of: "{{TITLE}}", with: title.replacingOccurrences(of: "\"", with: "'"))
        ]
        if let mock { out["tests/main.mock.json"] = String(decoding: StudioJSON.data(mock), as: UTF8.self) }
        for (path, text) in modules { out[path] = text.replacingOccurrences(of: "{{TITLE}}", with: title.replacingOccurrences(of: "\"", with: "'")) }
        return out
    }
}

public enum StudioTemplates {
    public static let author = "Dictator"

    static func chat(_ peer: String, _ title: String, unread: Int) -> [String: Any] {
        ["id": peer, "peerId": peer, "peer": ["id": peer, "kind": "group", "title": title, "username": NSNull(), "avatars": []],
         "title": title, "lastMessageTimestamp": 1_795_218_600, "unreadCount": unread, "isUnread": unread > 0, "isMuted": false]
    }

    static func message(_ id: String, _ peer: String, _ text: String, author: String = "Lena", incoming: Bool = true) -> [String: Any] {
        ["id": id, "peerId": peer, "author": ["title": author], "text": text, "timestamp": 1_795_218_600, "isIncoming": incoming, "media": []]
    }

    public static let kinds: [StudioTemplate] = [panel, sidePanel, menuAction, headerButton, chatBadge, widget, bubble, settingsPage, page, modalWindow, overlay, automation, watcher, command, chart, confirmedAction]

    public static func template(_ kind: String) -> StudioTemplate? {
        kinds.first { $0.kind == kind }
    }

    static let panel = StudioTemplate(
        kind: "panel",
        summary: "A floating panel opened from the chat menu, listing Telegram data (starts with chats that have unread messages).",
        entries: [["point": "floatingPanel", "id": "panel", "document": "main", "title": "{{TITLE}}"],
                  ["point": "chatMenu", "id": "menu", "document": "main", "title": "{{TITLE}}"]],
        permissions: [("chats.read", "Show which chats have unread messages.")],
        source: #"""
        import telegram

        state context = [:]
        state chats = nil from telegram.chats.list(folder: "root", count: 30)
        state rows = []

        on change(name) {
            if name == "chats" { withAnimation(0.2) { rows = filter(chats.items ?? [], c => c.unreadCount > 0) } }
        }

        Screen {
            SectionGap()
            Header(text: "{{TITLE}}").id("title")
            if count(rows) == 0 {
                EmptyState(text: "Nothing here right now").frame(height: 200).transition(.fade).id("empty")
            } else {
                Card {
                    for row, i in slice(rows, 0, 50) key row.id {
                        VStack(spacing: 0) {
                            if i > 0 { RowSeparator(inset: 46) }
                            PeerRow(id: "row:\(row.id)", avatar: row.peerId, title: row.title ?? "Chat", status: "\(row.unreadCount) unread", statusColor: "accent")
                        }.transition("fade")
                    }
                }.transition(.fade)
            }
        }
        """#,
        test: #"""
        test "lists chats with unread messages" {
            expect(element("title").text == "{{TITLE}}")
            expectCall("telegram.chats.list", args: ["root", 30])
            expect(element("row:peer:2:42").exists)
            expect(!element("row:peer:0:8").exists)
        }
        test "shows an empty state" {
            scenario("empty")
            expect(element("empty").exists)
        }
        """#,
        mock: ["libraries": ["telegram.chats.list": ["value": ["items": [chat("peer:2:42", "Design Team", unread: 5), chat("peer:0:8", "Mom", unread: 0)], "hasEarlier": false, "hasLater": false, "isLoading": false]]],
               "scenarios": ["empty": ["libraries": ["telegram.chats.list": ["value": ["items": [], "hasEarlier": false, "hasLater": false, "isLoading": false]]]]]]
    )

    static let sidePanel = StudioTemplate(
        kind: "side_panel",
        summary: "A panel docked beside the open chat (chat menu), showing that chat's latest messages.",
        entries: [["point": "sidePanel", "id": "side", "document": "main", "title": "{{TITLE}}"]],
        permissions: [("messages.read", "Show the latest messages of the chat you open it in.")],
        source: #"""
        import telegram

        state context = [:]
        state messages = [] from telegram.chats.lastMessages(peerId: context.peerId, count: 20)

        Screen {
            SectionGap()
            Header(text: "{{TITLE}}").id("title")
            Card {
                for item, i in slice(reverse(messages ?? []), 0, 50) key item.id {
                    VStack(spacing: 0) {
                        if i > 0 { RowSeparator() }
                        Row(id: "message:\(item.id)", height: 56) { RowTitleDesc(title: item.author.title ?? "", desc: item.text) }
                    }.transition("fade")
                }
            }
        }
        """#,
        test: #"""
        test "shows the chat's messages" {
            expect(element("title").exists)
            expectCall("telegram.chats.lastMessages", args: ["peer:2:42", 20])
            expect(element("message:message:2:42:0:5").exists)
        }
        """#,
        mock: ["libraries": ["telegram.chats.lastMessages": ["value": [message("message:2:42:0:5", "peer:2:42", "Hello")]]]]
    )

    static let menuAction = StudioTemplate(
        kind: "menu_action",
        summary: "An item in a message's context menu that opens a small panel working on that message (translate, explain, save…).",
        entries: [["point": "messageMenu", "id": "action", "document": "main", "title": "{{TITLE}}"]],
        permissions: [("messages.read", "Read the message you choose this on.")],
        source: #"""
        import telegram

        state context = [:]
        state message = nil from telegram.messages.get(id: context.messageId)
        state result = ""

        on open(id) {
            if id == "run" { withAnimation(0.2) { result = upper(message.text ?? "") } }
        }

        Screen {
            SectionGap()
            Header(text: "{{TITLE}}").id("title")
            Card {
                Text(message.text ?? "Open this from a message").font(.row).color(.text).padding(h: 14, v: 11).fillWidth().id("original")
                RowSeparator()
                ActionRow(title: "Run", id: "run")
            }
            if result != "" {
                VStack(spacing: 0, alignment: .leading) {
                    SectionGap()
                    Header(text: "Result")
                    Card { Text(result).font(.row).color(.text).padding(h: 14, v: 11).fillWidth().id("result") }
                }.fillWidth().transition(.fade)
            }
        }
        """#,
        test: #"""
        test "works on the chosen message" {
            expectCall("telegram.messages.get", args: ["message:2:42:0:7"])
            expect(element("original").text == "Bonjour")
            tap("run")
            expect(element("result").text == "BONJOUR")
        }
        """#,
        mock: ["libraries": ["telegram.messages.get": ["value": message("message:2:42:0:7", "peer:2:42", "Bonjour")]]]
    )

    static let headerButton = StudioTemplate(
        kind: "header_button",
        summary: "A button in the chat header that opens a panel about the open chat (counts its recent incoming and outgoing messages).",
        entries: [["point": "chatHeader", "id": "header", "document": "main", "title": "{{TITLE}}"],
                  ["point": "floatingPanel", "id": "panel", "document": "main", "title": "{{TITLE}}"]],
        permissions: [("messages.read", "Count the recent messages in the chat you open it from.")],
        source: #"""
        import telegram

        state context = [:]
        state messages = [] from telegram.chats.lastMessages(peerId: context.peerId, count: 40)

        Screen {
            let incoming = count(filter(messages ?? [], "isIncoming"))
            SectionGap()
            Header(text: "{{TITLE}}").id("title")
            Card {
                Row(id: "received") { RowTitle(text: "Received"); Spacer(); RowValue(text: "\(incoming)").contentTransition("numeric").id("incoming") }
                RowSeparator()
                Row(id: "sent") { RowTitle(text: "Sent"); Spacer(); RowValue(text: "\(count(messages ?? []) - incoming)").contentTransition("numeric").id("outgoing") }
            }
            Footer(text: "The last 40 messages of this chat.")
        }
        """#,
        test: #"""
        test "counts the chat's messages" {
            expect(element("incoming").text == "2")
            expect(element("outgoing").text == "1")
        }
        """#,
        mock: ["libraries": ["telegram.chats.lastMessages": ["value": [message("message:2:42:0:1", "peer:2:42", "a"), message("message:2:42:0:2", "peer:2:42", "b"), message("message:2:42:0:3", "peer:2:42", "c", author: "You", incoming: false)]]]]
    )

    static let chatBadge = StudioTemplate(
        kind: "chat_badge",
        summary: "A short label on chat-list rows (title up to 24 characters) with a chat-menu action that opens a panel for that chat.",
        entries: [["point": "chatListBadge", "id": "badge", "document": "main", "title": "{{TITLE}}"]],
        permissions: [("chats.read", "Know which chat the badge action was opened on."), ("profile.read", "Show the chat's name.")],
        source: #"""
        import telegram

        state context = [:]
        state peer = nil from telegram.profile.peer(id: context.peerId)

        Screen {
            SectionGap()
            Header(text: "{{TITLE}}").id("title")
            Card {
                Row(id: "peer", height: 50) {
                    Image(context.peerId ?? "").frame(width: 36, height: 36).cornerRadius(18).padding(trailing: 10)
                    RowTitle(text: peer.title ?? "Open this from a chat").id("chat")
                }
            }
        }
        """#,
        test: #"""
        test "names the chat" {
            expect(element("chat").text == "Design Team")
        }
        """#,
        mock: ["libraries": ["telegram.profile.peer": ["value": ["id": "peer:2:42", "kind": "group", "title": "Design Team", "username": NSNull(), "avatars": []]]]]
    )

    static let widget = StudioTemplate(
        kind: "widget",
        summary: "A card in the widget carousel showing one number or a short list (starts with the number of chats with unread messages).",
        entries: [["point": "widget", "id": "widget", "document": "main", "title": "{{TITLE}}"]],
        permissions: [("chats.read", "Count chats with unread messages.")],
        source: #"""
        import telegram

        state context = [:]
        state unread = [] from telegram.chats.unreadPeerIds(folder: "root")

        VStack(spacing: 6, alignment: .leading) {
            Text("{{TITLE}}").font(size: 13).color(.secondary).id("title")
            Text("\(count(unread ?? []))").font(size: 34, weight: .bold).id("value")
            Text("chats with unread messages").font(size: 12).color(.secondary)
        }.padding(16).fillWidth().fillHeight().background(.surface)
        """#,
        test: #"""
        test "shows the count" {
            expect(element("value").text == "3")
        }
        """#,
        mock: ["libraries": ["telegram.chats.unreadPeerIds": ["value": ["peer:2:42", "peer:2:43", "peer:0:7"]]]]
    )

    static let bubble = StudioTemplate(
        kind: "bubble",
        summary: "A live card or game inside the assistant's chat message, sent with send_widget name assistant.<name>; split into several documents for games and complex tools (starts with a tap counter whose header lives in documents/hud.loom).",
        entries: [["point": "message", "id": "bubble", "document": "main", "title": "{{TITLE}}"]],
        permissions: [],
        source: #"""
        import hud from "./hud.loom"

        state taps = 0
        state best = 0

        VStack(spacing: 8, alignment: .leading) {
            hud.Header(title: "{{TITLE}}", score: taps)
            Button("Tap") { withAnimation { taps += 1; best = max(best, taps) } }.id("tap")
            hud.Footer(text: "Best \(best)")
        }.padding(12).fillWidth()
        """#,
        test: #"""
        test "counts taps" {
            tap("tap")
            tap("tap")
            expect(element("score").text == "2")
        }
        """#,
        mock: nil,
        modules: ["documents/hud.loom": #"""
        component Header(title = "", score = 0) {
            HStack {
                Text(title).font(size: 17, weight: .bold)
                Spacer()
                Text("\(score)").font(.headline).color(.secondary).id("score")
            }
        }

        component Footer(text = "") {
            Text(text).font(.caption).color(.secondary)
        }
        """#]
    )

    static let page = StudioTemplate(
        kind: "page",
        summary: "A full page in the main window with Back, opened from the chat menu. Telegram draws an orange Plugin badge above it.",
        entries: [["point": "page", "id": "page", "document": "main", "title": "{{TITLE}}"]],
        permissions: [("ui.page", "Open this page in the main window when you choose it.")],
        source: #"""
        state context = [:]

        SettingsScreen {
            SectionGap()
            Header(text: "{{TITLE}}").id("title")
            Card { Text("Opened from the chat menu").font(.row).color(.text).padding(h: 14, v: 11).fillWidth().id("subtitle") }
            Footer(text: "Back returns to the chat.")
        }
        """#,
        test: #"""
        test "shows the page title" {
            expect(element("title").text == "{{TITLE}}")
        }
        """#,
        mock: nil
    )

    static let modalWindow = StudioTemplate(
        kind: "modal_window",
        summary: "A floating panel with a button that opens one plugin window over Telegram (plugin.openModal on a click).",
        entries: [["point": "floatingPanel", "id": "panel", "document": "main", "title": "{{TITLE}}"],
                  ["point": "modal", "id": "window", "document": "main", "title": "{{TITLE}}"]],
        permissions: [("ui.modal", "Open a window when you click the button.")],
        source: #"""
        import plugin

        state context = [:]

        on open(id) {
            if id == "open" { plugin.openModal("window", "Hello from the panel") }
        }

        Screen {
            SectionGap()
            Header(text: "{{TITLE}}").id("title")
            Card {
                if context.point == "modal" {
                    Text(context.payload ?? "").font(.row).color(.text).padding(h: 14, v: 11).fillWidth().id("message")
                } else {
                    ActionRow(title: "Open window", id: "open")
                }
            }
        }
        """#,
        test: #"""
        test "offers a button that opens the window" {
            expect(element("title").text == "{{TITLE}}")
            expect(element("open").exists)
        }
        """#,
        mock: nil
    )

    static let overlay = StudioTemplate(
        kind: "overlay",
        summary: "Effects drawn over a Telegram screen without changing it; clicks pass through (starts with snow falling over the music player, target screen:audio.profileplayer, drawn with Particles).",
        entries: [["point": "overlay", "id": "overlay", "document": "main", "title": "{{TITLE}}", "target": "screen:audio.profileplayer"]],
        permissions: [("ui.overlay", "Draw falling snow over the music player.")],
        source: #"""
        state context = [:]

        func snowing() = context.payload?.playing ?? true

        ZStack {
            if snowing() {
                Particles(birthRate: 5, lifetime: 12, lifetimeRange: 2, velocity: 42, velocityRange: 16, direction: 90, emissionRange: 24,
                          spinRange: 90, scaleRange: 0.45, alphaRange: 0.35, yAcceleration: 3,
                          color: "#ffffff", image: "snowflake", size: 16, y: 0, height: 0, shape: "line")
                    .fillWidth().fillHeight().id("flakes")
                Particles(birthRate: 14, lifetime: 12, velocity: 30, velocityRange: 12, direction: 90, emissionRange: 30,
                          scaleRange: 0.5, alphaRange: 0.4, color: "#ffffff", size: 4, y: 0, height: 0, shape: "line")
                    .fillWidth().fillHeight().id("dust")
            }
        }.fillWidth().fillHeight()
        """#,
        test: #"""
        test "snows over the player" {
            expect(element("flakes").exists)
            expect(element("dust").exists)
        }

        test "rests while the music is paused" {
            set(context: ["point": "overlay", "target": "screen:audio.profileplayer", "payload": ["playing": false]])
            expect(!element("flakes").exists)
        }
        """#,
        mock: nil
    )

    static let settingsPage = StudioTemplate(
        kind: "settings_page",
        summary: "A page in Settings where the user sets a value that other parts of the add-on read (kept in private storage).",
        entries: [["point": "settings", "id": "settings", "document": "main", "title": "{{TITLE}}"]],
        permissions: [("store", "Remember what you set on this page.")],
        source: #"""
        import store

        state context = [:]
        state saved = "" from store.watch("value", "")
        state draft = ""
        state feedback = ""

        on change(name) {
            if name == "saved" {
                draft = saved ?? ""
                if feedback == "Review in Telegram" { feedback = "Saved" }
            }
        }
        on open(id) {
            if id == "save" {
                if (saved ?? "") == draft {
                    feedback = "Saved"
                } else {
                    feedback = "Review in Telegram"
                    store.set("value", draft)
                }
            }
        }
        on storeError(reason, key) { feedback = "Couldn't save: \(reason)" }

        Screen {
            SectionGap()
            Header(text: "{{TITLE}}").id("title")
            Card { InputRow(text: $draft, id: "field", placeholder: "Value", limit: 200) }
            if feedback != "" { Footer(text: feedback).contentTransition("textMorph").transition(.fade).id("feedback") }
            SectionGap()
            Card { ActionRow(title: "Save", id: "save") }
        }
        """#,
        test: #"""
        test "saves the value" {
            type("field", "9-18")
            tap("save")
            expectCall("store.set", args: ["value", "9-18"])
            expect(element("feedback").text == "Review in Telegram")
        }
        """#,
        mock: nil
    )

    static let automation = StudioTemplate(
        kind: "automation",
        summary: "Runs in the background on a schedule (every 60 s to 24 h) and shows a notice when something needs attention; no view.",
        entries: [["point": "timer", "id": "timer", "document": "main", "title": "{{TITLE}}", "interval": 3600]],
        permissions: [("chats.read", "Check which chats have unread messages."), ("notifications", "Tell you when something needs attention.")],
        source: #"""
        import telegram
        import plugin

        state context = [:]
        state unread = nil from telegram.chats.unreadPeerIds(folder: "root")
        state notified = false

        on invoke(input) {}

        on change(name) {
            if name == "unread" && count(unread ?? []) > 0 && !notified {
                notified = true
                plugin.notify("You have \(count(unread)) chats with unread messages")
            }
        }

        Text("")
        """#,
        test: #"""
        test "notifies about unread chats" {
            expectCall("plugin.notify", args: ["You have 2 chats with unread messages"])
        }
        test "stays quiet when everything is read" {
            scenario("quiet")
            expectCall("plugin.notify", count: 0)
        }
        """#,
        mock: ["libraries": ["telegram.chats.unreadPeerIds": ["value": ["peer:2:42", "peer:2:43"]]],
               "scenarios": ["quiet": ["libraries": ["telegram.chats.unreadPeerIds": ["value": []]]]]]
    )

    static let watcher = StudioTemplate(
        kind: "watcher",
        summary: "Runs in the background for each incoming message and shows a notice when it matches (a word, a person); no view.",
        entries: [["point": "newMessage", "id": "watch", "document": "main", "title": "{{TITLE}}"]],
        permissions: [("messages.read", "Read incoming messages to look for what you asked."), ("notifications", "Tell you when a message matches.")],
        source: #"""
        import telegram
        import plugin

        state context = [:]
        state message = nil from telegram.messages.get(id: context.messageId)

        on invoke(input) {}

        on change(name) {
            if name == "message" && contains(lower(message.text ?? ""), "invoice") {
                plugin.notify("Invoice: \(message.text)")
            }
        }

        Text("")
        """#,
        test: #"""
        test "notifies about a matching message" {
            expectCall("plugin.notify", args: ["Invoice: Invoice attached"])
        }
        test "ignores other messages" {
            scenario("other")
            expectCall("plugin.notify", count: 0)
        }
        """#,
        mock: ["libraries": ["telegram.messages.get": ["value": message("message:2:42:0:7", "peer:2:42", "Invoice attached")]],
               "scenarios": ["other": ["libraries": ["telegram.messages.get": ["value": message("message:2:42:0:7", "peer:2:42", "Lunch?")]]]]]
    )

    static let command = StudioTemplate(
        kind: "command",
        summary: "A /command typed in a chat that opens a panel with what was typed after it (the trigger is the command name).",
        entries: [["point": "command", "id": "command", "document": "main", "title": "{{TITLE}}", "trigger": "note"]],
        permissions: [("store", "Remember the last thing you sent with the command.")],
        source: #"""
        import store

        state context = [:]
        state last = "" from store.watch("last", "")

        on invoke(input) {
            if (input.arguments ?? "") != "" { store.set("last", input.arguments) }
        }

        Screen {
            SectionGap()
            Header(text: "{{TITLE}}").id("title")
            Card { Text(context.arguments ?? "").font(.row).color(.text).padding(h: 14, v: 11).fillWidth().id("arguments") }
            Footer(text: "Type the command again to replace it.")
        }
        """#,
        test: #"""
        test "keeps what was typed" {
            expectCall("store.set", args: ["last", "buy milk"])
            expect(element("arguments").text == "buy milk")
        }
        """#,
        mock: ["state": ["context": ["point": "command", "name": "note", "arguments": "buy milk", "peerId": "peer:2:42"]]]
    )

    static let chart = StudioTemplate(
        kind: "chart",
        summary: "A floating panel with a bar chart (starts with who wrote the most among the chat's last 50 messages).",
        entries: [["point": "floatingPanel", "id": "chart", "document": "main", "title": "{{TITLE}}"],
                  ["point": "chatMenu", "id": "menu", "document": "main", "title": "{{TITLE}}"]],
        permissions: [("messages.read", "Count who wrote the recent messages in the chat you open it from.")],
        source: #"""
        import telegram

        state context = [:]
        state messages = [] from telegram.chats.lastMessages(peerId: context.peerId, count: 50)

        func bars() = sortBy(map(groupBy(messages ?? [], m => m.author.title ?? "Unknown"), g => ["id": g.key, "count": count(g.value)]), b => 0 - b.count)

        Screen {
            let top = max(1, first(bars()).count ?? 1)
            SectionGap()
            Header(text: "{{TITLE}}").id("title")
            Card {
                VStack(spacing: 10, alignment: .leading) {
                    for bar in slice(bars(), 0, 8) key bar.id {
                        HStack(spacing: 8) {
                            Text(bar.id).font(.body).color(.text).lineLimit(1).frame(width: 90)
                            Rectangle().frame(width: 8 + 180 * bar.count / top, height: 14).background(.accent).cornerRadius(4, curve: "continuous").animation(duration: 0.2, curve: "easeOut")
                            Text("\(bar.count)").font(.body).color(.secondary)
                        }.id("bar:\(bar.id)").transition("fade")
                    }
                }.padding(h: 14, v: 12).fillWidth()
            }
            Footer(text: "Who wrote the last 50 messages.")
        }
        """#,
        test: #"""
        test "draws a bar per author" {
            expect(element("bar:Lena").text == "Lena 2")
            expect(element("bar:Max").text == "Max 1")
        }
        """#,
        mock: ["libraries": ["telegram.chats.lastMessages": ["value": [message("message:2:42:0:1", "peer:2:42", "a"), message("message:2:42:0:2", "peer:2:42", "b"), message("message:2:42:0:3", "peer:2:42", "c", author: "Max")]]]]
    )

    static let confirmedAction = StudioTemplate(
        kind: "confirmed_action",
        summary: "A side panel with a foreground confirmed Telegram action (saves a reply draft and supports confirmed undo).",
        entries: [["point": "sidePanel", "id": "side", "document": "main", "title": "{{TITLE}}"]],
        permissions: [("chats.read", "Know which chat the action applies to."), ("drafts.write", "Propose saving a draft in the chat after your confirmation.")],
        source: #"""
        import telegram

        state context = [:]
        state draftText = "Thanks! Looking into this now."
        state status = ""
        state undoToken = ""

        on open(id) {
            if id == "propose" { emit("propose") } else if id == "undo" { emit("undoWrite") }
        }
        on propose() {
            try {
                let res = await telegram.write.saveDraft(context.peerId, draftText)
                status = res.status ?? ""
                undoToken = res.undoToken ?? ""
            } catch err {
                status = err.code ?? "error"
            }
        }
        on undoWrite() {
            try {
                let res = await telegram.write.undo(undoToken)
                status = res.status ?? ""
                if res.ok == true { undoToken = "" }
            } catch err {
                status = err.code ?? "error"
            }
        }

        Screen {
            SectionGap()
            Header(text: "{{TITLE}}").id("title")
            Card { InputRow(text: $draftText, id: "field", placeholder: "Draft", limit: 300) }
            if status != "" { Footer(text: status).transition(.fade).id("status") }
            SectionGap()
            Card {
                ActionRow(title: "Save draft…", id: "propose")
                if undoToken != "" {
                    VStack(spacing: 0) { RowSeparator(); ActionRow(title: "Undo…", id: "undo") }.transition(.fade)
                }
            }
        }
        """#,
        test: #"""
        test "proposes saving a draft with confirmation" {
            tap("propose")
            expectCall("telegram.write.saveDraft", args: ["peer:2:42", "Thanks! Looking into this now."])
            expect(element("status").text == "executed")
            expect(element("undo").exists)
        }
        """#,
        mock: ["libraries": ["telegram.write.saveDraft": ["value": ["ok": true, "status": "executed", "undoToken": "undo:1"]]]]
    )
}
