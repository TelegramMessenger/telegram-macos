import Foundation
import XCTest
import LoomCompiler
@testable import AssistantStudio

final class DocsSearchEvalTests: StudioTestCase {
    struct Case {
        let query: String
        let accepted: [String]

        init(_ query: String, _ accepted: [String]) {
            self.query = query
            self.accepted = accepted
        }

        func matches(_ id: String) -> Bool {
            accepted.contains { item in
                if id == item || id.hasPrefix(item + "#") { return true }
                guard item.hasSuffix("/") || item.hasSuffix(".") else { return false }
                return id.hasPrefix(item) || id == String(item.dropLast())
            }
        }
    }

    static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardizedFileURL

    static let everything: LoomDocIndex = {
        var sections = StudioDocs.sections()
        let widgets = repository.appendingPathComponent("tools/agent-harness/Sources/LoomWidgetKit/Resources/loom-widgets.md")
        if let text = try? String(contentsOf: widgets, encoding: .utf8) {
            sections += LoomDocs.markdownSections(text, id: "widget", topic: "widget", kind: "widget")
        }
        sections += LoomDocs.repositorySections(root: repository, paths: ["docs/START_HERE.md", "docs/loom"])
        return LoomDocIndex(sections)
    }()

    static let cases: [Case] = [
        Case("my latest unread messages", ["telegram.chats.unreadPeerIds", "telegram.messages.recent", "telegram.chats.unreadSummary", "telegram.chats.peerUnread", "telegram.chats.filtered"]),
        Case("chat avatar in a plugin", ["images/Image", "addon/images/images", "view/Image"]),
        Case("how to load more chats", ["telegram.chats.list", "telegram.chats.filtered", "modifier/loadMore", "docs/loom/engine/telegram-api/source-contract-cursors-rate-limits-and-lifetime"]),
        Case("title font size", ["theme/font-styles", "design/fonts", "modifier/font", "text/text-box-height"]),
        Case("a button in the chat header", ["place/chatHeader", "starter/header_button", "addon/examples/header_button"]),
        Case("how to animate a list row", ["animation/lists-and-structure", "modifier/transition", "modifier/animation", "lists/what-stays-put-when-a-list-changes"]),
        Case("plugin memory limit", ["addon/limits"]),
        Case("first-person controls in a widget", ["scene3d/cameras", "physics/game-input", "scene3d/characters-and-vehicles", "input/on-key", "input/"]),
        Case("a panel with the 10 latest unread messages", ["place/floatingPanel", "starter/panel", "addon/examples/panel", "telegram.chats.unreadPeerIds", "telegram.messages.recent", "telegram.chats.unreadSummary"]),
        Case("show photos from this chat", ["telegram.messages.media"]),
        Case("show the gift stickers I own", ["telegram.gifts.peer"]),
        Case("pinned messages of this chat", ["telegram.messages.pinned"]),
        Case("translate a message", ["telegram.messages.translate"]),
        Case("a widget with my Stars balance", ["telegram.stars.balance", "starter/widget"]),
        Case("notify me when someone reacts to my message", ["place/reaction", "telegram.events.onReaction", "telegram.messages.unseenReactions"]),
        Case("mute this chat for an hour", ["telegram.write.mute"]),
        Case("who is online among my contacts", ["telegram.contacts.withPresence"]),
        Case("summarize a long message", ["telegram.messages.summarize", "telegram.messages.summary"]),
        Case("reply to a message from a panel", ["telegram.write.reply", "telegram.write.sendText"]),
        Case("search messages across all chats", ["telegram.search.messages", "telegram.search.ranked"]),
        Case("unread mentions", ["telegram.messages.unseenMentions"]),
        Case("channel statistics", ["telegram.stats.channel"]),
        Case("admins of this group", ["telegram.chats.members"]),
        Case("remove that panel", ["tool/addon_remove", "tool/addon_set_enabled"]),
        Case("undo the last change", ["tool/addon_rollback", "telegram.write.undo", "tool/addon_history"]),
        Case("a settings page for my add-on", ["place/settings", "starter/settings_page", "addon/examples/settings_page"]),
        Case("open a full page game from the side panel", ["place/page", "starter/page", "addon/examples/page"]),
        Case("my chat folders", ["telegram.chats.folders", "telegram.chats.folderChats"]),
        Case("who read my message in the group", ["telegram.messages.readReceipts"]),
        Case("common chats with this person", ["telegram.profile.commonChats"]),
        Case("forum topics in this group", ["telegram.chats.threads", "telegram.chats.searchForumTopics", "telegram.chats.pinnedTopics"]),
        Case("schedule a message for tomorrow morning", ["telegram.write.scheduleMessage"]),
        Case("keep settings between sessions", ["library/store.", "permission/store", "addon/language/notes-for-add-ons"]),
        Case("fetch JSON from a website", ["library/network.get", "permission/network:<host>"]),
        Case("write a test with mock data", ["addon/tests", "testing/mock-files-and-scenarios"]),
        Case("permission to read messages", ["permission/messages.read"]),
        Case("two way binding for a text field", ["state/bindings", "view/TextField", "state/controls-bound-and-plain-value-forms"]),
        Case("keyboard shortcuts", ["input/on-key", "input/on-fieldkey-on-paste", "docs/loom/tools/editor/keyboard-shortcuts"]),
        Case("show a toast for a few seconds", ["overlays/toast-with-a-timer"]),
        Case("confirmation dialog before deleting", ["overlays/confirmation"]),
        Case("dark theme colors", ["theme", "theme/colour-tokens", "design/colors", "theme/colour-modifiers"]),
        Case("spacing between rows in a card", ["modifier/rowSpacing", "design/spacing-radii-and-sizes", "design/settings-page-in-cards"]),
        Case("empty state when there is no data", ["design/empty-state"]),
        Case("pie chart", ["view/PieChart"]),
        Case("format a price as currency", ["function/formatCurrency", "library/format.currency"]),
        Case("rounded corners", ["modifier/cornerRadius", "modifier/corners"]),
        Case("sticky section headers in a list", ["modifier/sticky", "lists/collapsing-a-section"]),
        Case("send a calculator widget to the chat", ["widget", "widget/widget-essentials", "place/message", "starter/bubble"]),
        Case("find the screen behind a string on the display", ["docs/START_HERE/3-finding-the-screen-behind-something-on-the-display"]),
        Case("live reload of a loom screen", ["docs/loom/tools/live-reload", "docs/START_HERE/the-loop-edit-the-.loom-see-it-live", "docs/loom/screens/files-and-overrides/overrides-and-live-reload"]),
        Case("untrusted image parsing in XPC services", ["docs/START_HERE/10-untrusted-data-and-xpc-services"]),
        Case("telegram.chats.filtered", ["telegram.chats.filtered"]),
        Case("paddng", ["modifier/padding"]),
        Case("adding a new message kind to chat history", ["docs/START_HERE/adding-a-message-kind", "docs/START_HERE/from-history-entry-to-row"]),
        Case("click and screenshot the running debug app", ["docs/loom/tools/dev-inspector/"]),
        Case("slider with steps", ["view/StepSlider", "view/Slider"])
    ]

    static func json(_ value: Any) -> String {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else { return "\(value)" }
        return String(decoding: data, as: UTF8.self)
    }

    static func median(_ values: [Int]) -> Int {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }

    func testDocsSearchEval() throws {
        let index = Self.everything
        var first = 0
        var top3 = 0
        var searchBytes: [Int] = []
        var replyBytes: [Int] = []
        var lines: [String] = []
        for item in Self.cases {
            let ids = index.rank(item.query, limit: 3).map(\.section.id)
            let hit1 = ids.first.map(item.matches) ?? false
            let hit3 = ids.contains(where: item.matches)
            if hit1 { first += 1 }
            if hit3 { top3 += 1 }
            let text = index.search(item.query) { "read(\($0))" } ?? ""
            searchBytes.append(text.utf8.count)
            var reply = agent.perform("addon_capabilities", ["query": item.query])
            reply.removeValue(forKey: "ok")
            replyBytes.append(Self.json(reply).utf8.count)
            lines.append("\(hit1 ? "1" : hit3 ? "3" : "-") \(item.query) → \(ids.joined(separator: ", "))")
        }
        let count = Self.cases.count
        let started = Date()
        let studio = LoomDocIndex(StudioDocs.sections())
        let buildTime = Int(Date().timeIntervalSince(started) * 1000)
        let queryStarted = Date()
        for item in Self.cases { _ = studio.rank(item.query, limit: 10) }
        let queryTime = Int(Date().timeIntervalSince(queryStarted) * 1000) / count
        let report = lines.joined(separator: "\n") + "\n" + """
        docs search eval: \(count) requests
        hit@1 \(first)/\(count), hit@3 \(top3)/\(count)
        search answer bytes: median \(Self.median(searchBytes)), max \(searchBytes.max() ?? 0)
        addon_capabilities(query) bytes: median \(Self.median(replyBytes)), max \(replyBytes.max() ?? 0)
        index: \(index.sections.count) sections, \(index.sections.reduce(0) { $0 + $1.text.utf8.count }) bytes
        add-on index: \(studio.sections.count) sections, \(studio.sections.reduce(0) { $0 + $1.text.utf8.count }) bytes, built in \(buildTime) ms, \(queryTime) ms per query (debug build)
        """
        print(report)
        if let path = ProcessInfo.processInfo.environment["DOCS_EVAL_REPORT"] {
            try report.write(toFile: path, atomically: true, encoding: .utf8)
        }
        XCTAssertGreaterThanOrEqual(top3 * 100, count * 85, report)
        XCTAssertGreaterThanOrEqual(first * 100, count * 65, report)
        XCTAssertLessThanOrEqual(searchBytes.max() ?? 0, 6_500, report)
        XCTAssertLessThanOrEqual(replyBytes.max() ?? 0, 12_000, report)
    }

    func testDumpSectionIds() throws {
        guard let path = ProcessInfo.processInfo.environment["DOCS_INDEX_DUMP"] else { return }
        var lines: [String] = []
        for section in Self.everything.sections { lines.append("\(section.text.utf8.count)\t\(section.kind)\t\(section.id)\t\(section.title)") }
        try lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }
}
