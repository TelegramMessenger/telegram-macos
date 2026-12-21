import Foundation
import LoomTelegram

extension LoomDesignGuide {
    public static let appOnlySnippets: Set<String> = ["Modal with the host header", "Panel with its own header", "Empty state", "Settings page as a description", "Header over scrolling content"]
    static let appOnlyRules = ["meta presentation", "loom shot"]
    static let appOnlyRows = ["meta"]
    static let ruleReplacements = [
        ("an icon or the duck (100 to 120)", "`EmptyState(text:, header:, icon:)` or an icon"),
        (" (app hosts also animate structure for 0.2 s unless `meta structuralAnimation = 0`)", "")
    ]
    static let appOnlySections: Set<String> = ["Screen structure", "Guidelines: good and bad UI", "Snippets: copy-ready recipes"]

    public static let addonSnippets: [(title: String, source: String)] = [
        ("Empty, loading and error states", #"""
        state phase = "empty"
        on open(id) { if id == "retry" { withAnimation(0.2) { phase = "loading" } } }
        VStack(spacing: 0) {
            if phase == "loading" {
                LoadingState().transition(.fade)
            } else if phase == "empty" {
                EmptyState(text: "Nothing here yet. New items appear as they arrive.", header: "No items").transition(.fade)
            } else {
                Screen { SectionGap(); Card { ActionRow(title: "Try again", id: "retry") } }.transition(.fade)
            }
        }.frame(minHeight: 260).fillWidth().fillHeight().background(.background).animation(duration: 0.2, curve: "easeOut")
        """#),
        ("Chats from Telegram with avatars", #"""
        import telegram
        state chats = nil from telegram.chats.list(folder: "root", count: 30)
        state picked = ""
        on open(id) { picked = id }
        Screen {
            SectionGap()
            Header(text: "Unread chats")
            if chats == nil {
                Card { LoadingRow() }
            } else {
                Card {
                    for c, i in slice(filter(chats.items ?? [], c => c.unreadCount > 0), 0, 50) key c.id {
                        VStack(spacing: 0) {
                            if i > 0 { RowSeparator(inset: 46) }
                            PeerRow(id: c.peerId, avatar: c.peerId, title: c.title ?? "Chat", status: "\(c.unreadCount) unread", value: picked == c.peerId ? "Opened" : "")
                        }.transition("fade")
                    }
                }
            }
            Footer(text: "Tap a chat to mark it.")
        }
        """#),
        ("Choice list with a check mark", #"""
        state choice = "week"
        on open(id) { withAnimation(0.2) { choice = id } }
        Screen {
            SectionGap()
            Header(text: "Remind me")
            Card {
                for o, i in [["id": "day", "title": "Every day"], ["id": "week", "title": "Every week"], ["id": "never", "title": "Never"]] key o.id {
                    VStack(spacing: 0) {
                        if i > 0 { RowSeparator() }
                        Row(id: o.id) { RowTitle(text: o.title); Spacer(); RowCheck(on: choice == o.id) }
                    }
                }
            }
        }
        """#)
    ]

    public static var addons: String? {
        text.map(addonGuide)
    }

    public static var addonSnippetSources: [String] {
        guard let addons else { return [] }
        return snippets(in: addons)
    }

    static func sections(_ text: String) -> [(title: String, body: String)] {
        var out: [(title: String, body: String)] = []
        var title = ""
        var lines: [String] = []
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("## ") {
                out.append((title, lines.joined(separator: "\n")))
                title = String(line.dropFirst(3))
                lines = []
            } else {
                lines.append(line)
            }
        }
        out.append((title, lines.joined(separator: "\n")))
        return out
    }

    static func addonRules(_ body: String) -> String {
        var rules: [String] = []
        for line in body.components(separatedBy: "\n") {
            guard let dot = line.firstIndex(of: "."), let number = Int(line[..<dot]), number > 0 else { continue }
            let rule = line[line.index(after: dot)...].trimmingCharacters(in: .whitespaces)
            if appOnlyRules.contains(where: { rule.contains($0) }) { continue }
            var adapted = rule
            for (app, addon) in ruleReplacements { adapted = adapted.replacingOccurrences(of: app, with: addon) }
            rules.append(adapted)
        }
        rules.append("**Check light and dark:** `addon_preview` with theme `\"night\"` as well as the default day theme.")
        return rules.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
    }

    static func addonSnippetsSection(_ body: String) -> String {
        var out: [String] = []
        var skipping = false
        for line in body.components(separatedBy: "\n") {
            if line.hasPrefix("### ") { skipping = appOnlySnippets.contains(String(line.dropFirst(4))) }
            if !skipping { out.append(line) }
        }
        while out.last?.isEmpty == true { out.removeLast() }
        for snippet in addonSnippets {
            out.append("")
            out.append("### " + snippet.title)
            out.append("")
            out.append("```loom")
            out.append(snippet.source)
            out.append("```")
        }
        return out.joined(separator: "\n")
    }

    static func addonComponents(_ body: String) -> String {
        let available = Set(LoomAddonPrelude.components)
        var out: [String] = []
        var listed = Set<String>()
        for line in body.components(separatedBy: "\n") {
            if line.hasPrefix("The prelude") {
                out.append("The components add-ons get, by how many app screens use them (parameters with defaults; `{ … }` takes content).")
                out.append("")
                continue
            }
            guard line.hasPrefix("| `") else {
                if line.hasPrefix("|") { out.append(line) }
                continue
            }
            let name = String(line.dropFirst(3).prefix { $0.isLetter || $0.isNumber })
            guard available.contains(name) else { continue }
            listed.insert(name)
            out.append(line)
        }
        var rest: [String] = []
        for signature in LoomAddonPrelude.signatures() {
            let name = String(signature.prefix { $0.isLetter || $0.isNumber })
            if !listed.contains(name) { rest.append("`" + signature + "`") }
        }
        out.append("")
        out.append("Also available: " + rest.joined(separator: ", ") + ".")
        return out.joined(separator: "\n")
    }

    static func addonRows(_ body: String) -> String {
        body.components(separatedBy: "\n").filter { line in
            !(line.hasPrefix("|") && appOnlyRows.contains { line.contains("`" + $0) || line.contains(" " + $0 + " ") })
        }.joined(separator: "\n")
    }

    static var addonNotes: String {
        let events = [
            "`Row`, `LinkRow`, `ActionRow` and `PeerRow` emit `open(id)`; `SwitchRow` and `PeerRow(switchable: true)` emit `toggle(id)`; `SelectorRow` emits `select(id)`, `SegmentRow` and `StepSliderRow` emit `select(id, value)`",
            "`InputRow` emits `input(id, text)` as the user types and `submit(id)` on Return; `PeerRow` also emits `pick(id)` (select:), `remove(id)` (deleting:), `action(id, actionId)` (actions:), `button(id)` and `tag(id)`",
            "rows emit `menu(id)` on a right click and `disabled(id)` when tapped while disabled"
        ]
        let icons = LoomAddonPrelude.icons.sorted().map { "`\($0)`" }.joined(separator: ", ")
        let lines = [
            "- **Components come with the add-on compiler.** Every add-on document and message widget can use the components below without importing anything; a component you declare with the same name replaces the built-in one. They are Telegram's own components, so spacing, fonts, colors, press feedback and motion match the app and follow the user's theme.",
            "- **Taps reach your handlers.** A component reports a tap by emitting an event with its `id`, and the document's handler of the same name runs: declare `on open(id) { … }`, `on toggle(id) { … }`, `on select(id, value) { … }`. " + events.joined(separator: "; ") + ". An event without a handler does nothing. For your own views use `Button { … }` or `.onTap { … }`.",
            "- **Theme icons:** " + icons + ". Other names draw SF Symbols (`Image(\"star.fill\")`), and package images come from `assets/` (`Image(\"logo.png\")`). In message widgets theme icons don't draw; use SF Symbols there.",
            "- **Avatars:** `PeerRow(id: chat.peerId, avatar: chat.peerId, title: …)` or `Image(peerId)` draws the avatar when the add-on has a read permission that covers the peer (topic images); otherwise the circle stays empty.",
            "- `Header` and `Footer` show plain text in add-ons (no markdown links); `PeerRow` has no emoji-status marks.",
            "- The host draws the chrome of panels, pages and windows (title, close, the Plugin badge): start the content with `Screen { SectionGap() … }` and don't draw a modal header, `meta` presentation, `navigate.*`, Lottie or `Media`. Open other places with `plugin.openPanel`, `plugin.openPage` or `plugin.openModal`.",
            "- Strings: `l10n(\"Key\")` reads the add-on's own `l10n/<lang>.json`."
        ]
        return lines.joined(separator: "\n")
    }

    static func addonGuide(_ text: String) -> String {
        var out = "# Telegram look for add-ons\n\n"
        out += "Build add-on screens from Telegram's components so they look and animate like the app from the first version. "
        out += "The rules and tables come from the app's design guide, measured from the app's screens; the parts add-ons can't use are left out, "
        out += "and every snippet compiles and validates as an add-on (a test checks it). Read this before building any view.\n\n"
        out += "## In add-ons\n\n" + addonNotes
        for section in sections(text) where !section.title.isEmpty && !appOnlySections.contains(section.title) {
            let body: String
            switch section.title {
            case "Rules": body = addonRules(section.body)
            case "Snippets": body = addonSnippetsSection(section.body)
            case "Components": body = addonComponents(section.body)
            default: body = addonRows(section.body)
            }
            let trimmed = body.trimmingCharacters(in: .newlines)
            out += "\n\n## \(section.title)\n\n\(trimmed)"
        }
        return out + "\n"
    }
}
