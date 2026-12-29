import PlatformServices
import Colors; import Foundation
import LoomCore; import LoomUI
import TelegramCore
import ChatModeTypes

public final class ChatCompactListHeaderCache {
    public struct Key: Hashable {
        public let peerId: EnginePeer.Id?
        public let text: String
        public let color: PlatformColor
        public let font: LoomFont
        public let openChat: Bool

        public init(peerId: EnginePeer.Id?, text: String, color: PlatformColor, font: LoomFont, openChat: Bool) {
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

    private let lines = MemoryCache<Key, Line>(maximumCount: 512)

    public func line(_ key: Key, make: () -> ChatTextSpans) -> Line? {
        lines.value(key) {
            let spans = make()
            guard let layout = spans.layout(width: 10_000), layout.host.lines.count == 1, layout.selectionText != nil else { return nil }
            return Line(host: spans.decorated(layout.host), spans: spans)
        }
    }
}
