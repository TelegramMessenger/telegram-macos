import Foundation
import XCTest
@testable import AssistantStudio

final class LookupEvalTests: StudioTestCase {
    struct Case {
        let query: String
        let needs: [[String]]

        init(_ query: String, _ needs: [[String]]) {
            self.query = query
            self.needs = needs
        }
    }

    static let topK = 6

    static let cases: [Case] = [
        Case("a panel with the 10 latest unread messages", [["floatingPanel", "sidePanel"], ["telegram.messages.unread"], ["isRead", "unreadCount"]]),
        Case("a window showing my ten newest unread messages", [["floatingPanel", "sidePanel"], ["telegram.messages.unread"], ["isRead", "unreadCount"]]),
        Case("my latest unread messages", [["telegram.messages.unread"], ["cursor"]]),
        Case("load more chats", [["telegram.chats.list", "telegram.chats.filtered"], ["nextCursor"], ["loadMore"]]),
        Case("a list of chats with avatars", [["telegram.chats.list", "telegram.chats.filtered"], ["Image("], ["peerId", "peer.id"]]),
        Case("chat list with profile pictures", [["telegram.chats.list", "telegram.chats.filtered"], ["Image("], ["peerId", "peer.id"]]),
        Case("show photos from this chat", [["telegram.messages.media"], ["photo:"], ["Image("]]),
        Case("show the gift stickers I own", [["telegram.gifts.peer"], ["sticker:gift:"]]),
        Case("pinned messages of this chat in a side panel", [["telegram.messages.pinned"], ["sidePanel"]]),
        Case("translate a message", [["telegram.messages.translate"], ["messageMenu", "menu_action"]]),
        Case("translate this message into English", [["telegram.messages.translate"]]),
        Case("a widget with my Stars balance", [["telegram.stars.balance"], ["widget"]]),
        Case("Stars balance widget", [["telegram.stars.balance"], ["widget"]]),
        Case("notify me when someone reacts to my message", [["\"reaction\"", "reaction point", "telegram.events.onReaction"], ["plugin.notify", "notifications"]]),
        Case("when a new message arrives show a notice", [["newMessage", "watcher"], ["plugin.notify", "notifications"]]),
        Case("snowflakes in the music player", [["overlay"], ["Particles"]]),
        Case("effect over the whole window", [["overlay"], ["whole main window"]]),
        Case("click on the overlay opens the message", [["overlay"], ["plugin.openChat"], ["messageId"]]),
        Case("drag an overlay element and remember its position", [["overlay"], ["plugin.remember"], ["plugin.recall"], ["onDrag"]]),
        Case("overlay on the chat list", [["overlay"], ["chatList", "leftColumn"]]),
        Case("animate something over the right pane when a message arrives", [["overlay"], ["rightColumn"], ["newMessage"], ["plugin.overlay"], ["keyframes"]]),
        Case("mascot runs across the screen on a new message", [["overlay"], ["newMessage"], ["plugin.overlay"], ["keyframes"]]),
        Case("a mascot runs across the screen when a message arrives", [["overlay"], ["newMessage"], ["plugin.overlay"], ["keyframes"]]),
        Case("confetti over the chat", [["overlay"]]),
        Case("make the player festive with falling snow", [["overlay"], ["screen:audio.profileplayer"]]),
        Case("a button in the chat header", [["chatHeader", "header_button"]]),
        Case("header button for the chat", [["chatHeader", "header_button"]]),
        Case("mute this chat for an hour", [["telegram.write.mute"], ["chats.write"]]),
        Case("turn off notifications in this chat for an hour", [["telegram.write.mute"]]),
        Case("who is online among my contacts", [["telegram.contacts.withPresence"]]),
        Case("summarize a long message", [["telegram.messages.summarize"]]),
        Case("reply to a message from a panel", [["telegram.write.reply", "telegram.write.sendText"], ["messages.write"]]),
        Case("search messages across all chats", [["telegram.search.messages", "telegram.search.ranked"]]),
        Case("unread mentions", [["telegram.messages.unseenMentions"]]),
        Case("every morning remind me about unread chats", [["timer", "automation"], ["telegram.chats.unreadPeerIds", "telegram.chats.unreadSummary", "telegram.chats.peerUnread"]]),
        Case("channel statistics", [["telegram.stats.channel"]]),
        Case("admins of this group", [["telegram.chats.members"]]),
        Case("a widget with my TON wallet and payments", [["unavailable", "can't"]]),
        Case("remove that panel", [["addon_remove"]]),
        Case("a settings page for my add-on", [["settings_page", "\"settings\""], ["store"]]),
        Case("a game opened from the side panel that replaces the chat area", [["\"name\":\"page\""], ["plugin.openPage"]]),
        Case("open my game full-screen instead of the chat", [["\"name\":\"page\""], ["plugin.openPage"]]),
        Case("open a page from my panel", [["\"name\":\"page\""], ["plugin.openPage"]]),
        Case("show the boost level of this channel", [["telegram.chats.boostStatus", "telegram.chats.boostsAndPremium"]]),
        Case("list my sticker packs", [["telegram.stickers.myPacks", "telegram.stickers.packs", "telegram.stickers.installedItems"]]),
        Case("common chats with this person", [["telegram.profile.commonChats"]]),
        Case("recent Stars transactions", [["telegram.stars.transactions"]]),
        Case("who read my message in the group", [["telegram.messages.readReceipts"]]),
        Case("list the commands of this bot", [["telegram.bots.commands"]]),
        Case("my chat folders", [["telegram.chats.folders"]]),
        Case("who has read my message", [["telegram.messages.readReceipts"]]),
        Case("chats we have in common", [["telegram.profile.commonChats"]]),
        Case("forum topics in this group", [["telegram.chats.threads", "telegram.chats.searchForumTopics", "telegram.chats.pinnedTopics"]])
    ]

    static func json(_ value: Any) -> String {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else { return "\(value)" }
        return String(decoding: data, as: UTF8.self)
    }

    static func found(_ needs: [[String]], in text: String) -> Int {
        let lower = text.lowercased()
        return needs.filter { group in group.contains { lower.contains($0.lowercased()) } }.count
    }

    func testLookupEval() throws {
        var needed = 0
        var hitAll = 0
        var hitTop = 0
        var passedAll = 0
        var passedTop = 0
        var bytes: [Int] = []
        var lines: [String] = []
        var dump: [String] = []
        for item in Self.cases {
            let reply = agent.perform("addon_capabilities", ["query": item.query])
            let matches = reply["matches"] as? [[String: Any]] ?? []
            var visible = reply
            visible.removeValue(forKey: "ok")
            let full = Self.json(visible)
            var top = visible
            top["matches"] = Array(matches.prefix(Self.topK))
            let topText = Self.json(top)
            let all = Self.found(item.needs, in: full)
            let first = Self.found(item.needs, in: topText)
            needed += item.needs.count
            hitAll += all
            hitTop += first
            if all == item.needs.count { passedAll += 1 }
            if first == item.needs.count { passedTop += 1 }
            bytes.append(full.utf8.count)
            dump.append("## " + item.query + "\n" + full)
            lines.append("\(all == item.needs.count ? "ok  " : "MISS") \(all)/\(item.needs.count) top\(Self.topK) \(first)/\(item.needs.count) \(full.utf8.count) B  \(item.query)")
        }
        let total = bytes.reduce(0, +)
        let average = total / max(1, bytes.count)
        let report = lines.joined(separator: "\n") + "\n" + """
        lookup eval: \(Self.cases.count) requests, \(needed) required names
        whole reply: \(hitAll)/\(needed) names, \(passedAll)/\(Self.cases.count) requests fully answered
        top \(Self.topK) matches: \(hitTop)/\(needed) names, \(passedTop)/\(Self.cases.count) requests fully answered
        bytes: average \(average), max \(bytes.max() ?? 0), total \(total)
        """
        print(report)
        XCTAssertGreaterThanOrEqual(passedAll * 10, Self.cases.count * 9, report)
        XCTAssertLessThanOrEqual(average, 4000, report)
        if let path = ProcessInfo.processInfo.environment["LOOKUP_EVAL_REPORT"] {
            try report.write(toFile: path, atomically: true, encoding: .utf8)
            try dump.joined(separator: "\n\n").write(toFile: path + ".replies", atomically: true, encoding: .utf8)
        }
    }
}
