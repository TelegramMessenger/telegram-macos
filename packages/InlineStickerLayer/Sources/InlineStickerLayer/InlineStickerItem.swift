import Foundation
import LoomCore
import Strings
import TelegramUtils
import TelegramCore
import Postbox
import InputView
import LottiePlayer

public final class InlineStickerItem : NSObject {

    public enum Source : ValueEquatable {
        case attribute(TextInputTextCustomEmojiAttribute)
        case reference(StickerPackItem)
        case avatar(EnginePeer)
        case rendered(LoomPixelImage)

        public func isValueEqual(to rhs: Source) -> Bool {
            let lhs = self
            switch (lhs, rhs) {
            case let (.attribute(l), .attribute(r)):
                return l.hasSameRendering(as: r)
            case let (.reference(l), .reference(r)):
                return l.file.fileId == r.file.fileId
            case let (.avatar(l), .avatar(r)):
                return l.id == r.id
            case let (.rendered(l), .rendered(r)):
                return l === r
            default:
                return false
            }
        }
    }

    public static func loomEmojiId(_ value: Any) -> String? {
        guard let item = value as? InlineStickerItem, case let .attribute(emoji) = item.source else { return nil }
        return "\(emoji.fileId)"
    }

    public let source: Source
    public let playPolicy: LottiePlayPolicy?
    public init(source: Source, playPolicy: LottiePlayPolicy? = nil) {
        self.source = source
        self.playPolicy = playPolicy
        super.init()
    }
}

extension InlineStickerItem: EmbeddedCustomEmojiAttributeValue {
    public var customEmojiAttribute: TextInputTextCustomEmojiAttribute? {
        if case let .attribute(attribute) = source {
            return attribute
        }
        return nil
    }
}
