import Colors; import Foundation
import LoomCore; import LoomUI
import Postbox
import ChatModeTypes

public final class ChatCompactListHeaderCache {
    public struct Key: Hashable {
        public let peerId: PeerId?
        public let text: String
        public let color: PlatformColor
        public let font: LoomFont
        public let openChat: Bool

        public init(peerId: PeerId?, text: String, color: PlatformColor, font: LoomFont, openChat: Bool) {
            self.peerId = peerId
            self.text = text
            self.color = color
            self.font = font
            self.openChat = openChat
        }
    }

    public struct Line {
        public let host: LoomHostTextLayout
        public let spans: ChatTextSpans
    }

    public init() {}

    private static let limit = 512
    private let lock = NSLock()
    private var lines: [Key: Line] = [:]

    public func line(_ key: Key, make: () -> ChatTextSpans) -> Line? {
        lock.lock()
        let cached = lines[key]
        lock.unlock()
        if let cached { return cached }
        let spans = make()
        guard let layout = spans.layout(width: 10_000), layout.host.lines.count == 1, layout.selectionText != nil else { return nil }
        let line = Line(host: spans.decorated(layout.host), spans: spans)
        lock.lock()
        if lines.count >= Self.limit { lines.removeAll(keepingCapacity: true) }
        lines[key] = line
        lock.unlock()
        return line
    }
}
