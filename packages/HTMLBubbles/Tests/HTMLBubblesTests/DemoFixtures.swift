import Foundation
import TelegramCore
@testable import HTMLBubbles

enum DemoFixtures {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")

    static let files: [(name: String, html: String)] = {
        let names = ["ported", "widget-sandbox/showcase", "widget-sandbox/generated", "widget-sandbox/common", "widget-sandbox/compat"].flatMap { group -> [String] in
            let paths = FileManager.default.enumerator(atPath: root.appendingPathComponent(group).path)?.compactMap { $0 as? String } ?? []
            return paths.filter { $0.hasSuffix(".html") }.sorted().map { group + "/" + $0 }
        }
        return (names.filter { !$0.contains("/stress/") } + names.filter { $0.contains("/stress/") }).compactMap { name in
            (try? String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)).map { (name, $0) }
        }
    }()

    final class Weak<Value: AnyObject> {
        weak var value: Value?
        init(_ value: Value) { self.value = value }
    }

    static func states(_ engine: HTMLRenderEngine) -> [HTMLBubbleState] {
        files.map { HTMLBubbleState(html: $0.html, outgoing: false, engine: engine, selfContained: true) }
    }

    static func makeUser(id: EnginePeer.Id, name: String, isBot: Bool) -> TelegramUser {
        let parts = name.components(separatedBy: " ")
        return TelegramUser(id: id, accessHash: nil, firstName: parts[0], lastName: parts.dropFirst().joined(separator: " "), username: nil, phone: nil, photo: [], botInfo: isBot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}
