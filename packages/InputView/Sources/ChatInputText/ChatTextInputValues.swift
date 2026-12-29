import Foundation
import PlatformServices
import TelegramCore

public struct TextInputTextUrlAttribute: Hashable {
    public let url: String

    public init(url: String) { self.url = url }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.url.utf8.elementsEqual(rhs.url.utf8) }
}

package struct TextInputTextDateAttribute: Hashable {
    let date: Int32
    var format: MessageTextEntityType.DateTimeFormat? = .dateAndTime

    package func hash(into hasher: inout Hasher) { hasher.combine(date) }
}

public extension MessageTextEntityType.DateTimeFormat {
    static let dateAndTime: Self = .full(timeFormat: .short, dateFormat: .short, dayOfWeek: false)

    init?(stored value: Int32) {
        guard value != 0 else { return nil }
        self.init(rawValue: value)
    }
}

public final class TextInputTextQuoteAttribute: Hashable {
    public let collapsed: Bool
    public let pasted: Bool
    public init(collapsed: Bool, pasted: Bool = false) {
        self.collapsed = collapsed
        self.pasted = pasted
    }

    public static func == (lhs: TextInputTextQuoteAttribute, rhs: TextInputTextQuoteAttribute) -> Bool { lhs === rhs }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

public final class TextInputTextCustomEmojiAttribute: Hashable, Codable {
    private enum CodingKeys: String, CodingKey {
        case collectionId
        case fileId
        case file
        case emoji
    }

    public let collectionId: EngineItemCollectionId?
    public let fileId: Int64
    public let file: TelegramMediaFile?
    public let emoji: String
    public let color: PlatformColor?

    public init(collectionId: EngineItemCollectionId? = nil, fileId: Int64, file: TelegramMediaFile?, emoji: String, color: PlatformColor? = nil) {
        self.collectionId = collectionId
        self.fileId = fileId
        self.file = file
        self.emoji = emoji
        self.color = color
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.collectionId = try container.decodeIfPresent(EngineItemCollectionId.self, forKey: .collectionId)
        self.fileId = try container.decode(Int64.self, forKey: .fileId)
        self.file = try container.decodeIfPresent(TelegramMediaFile.self, forKey: .file)
        self.emoji = try container.decode(String.self, forKey: .emoji)
        self.color = nil
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(self.collectionId, forKey: .collectionId)
        try container.encode(self.fileId, forKey: .fileId)
        try container.encodeIfPresent(self.file, forKey: .file)
        try container.encodeIfPresent(self.emoji, forKey: .emoji)

    }

    public func hasSameRendering(as other: TextInputTextCustomEmojiAttribute) -> Bool {
        fileId == other.fileId && file == other.file && emoji == other.emoji && color == other.color
    }

    public static func == (lhs: TextInputTextCustomEmojiAttribute, rhs: TextInputTextCustomEmojiAttribute) -> Bool { lhs === rhs }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

public protocol EmbeddedCustomEmojiAttributeValue {
    var customEmojiAttribute: TextInputTextCustomEmojiAttribute? { get }
}

public final class ChatTextInputTextMentionAttribute: Hashable {
    public let peerId: EnginePeer.Id

    public init(peerId: EnginePeer.Id) { self.peerId = peerId }

    public static func == (lhs: ChatTextInputTextMentionAttribute, rhs: ChatTextInputTextMentionAttribute) -> Bool { lhs === rhs }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
