import Strings
import TelegramCore
import ColorPalette

public struct UniqueGiftBackgroundContent: Equatable {
    public enum Pattern: ValueEquatable {
        case file(TelegramMediaFile)
        case fileId(Int64)

        public var fileId: Int64 {
            switch self {
            case let .file(file):
                return file.fileId.id
            case let .fileId(id):
                return id
            }
        }

        public func isValueEqual(to rhs: Pattern) -> Bool {
            fileId == rhs.fileId
        }
    }

    public let colors: UniqueGiftColors
    public let pattern: Pattern?

    public init(colors: UniqueGiftColors, pattern: Pattern?) {
        let filter = ContentFilter.current
        self.colors = filter.isIdentity ? colors : colors.mapped { filter.apply(rgb: $0) }
        self.pattern = pattern
    }

    public init?(emojiStatus: PeerEmojiStatus) {
        guard case let .starGift(_, _, _, _, patternFileId, innerColor, outerColor, patternColor, _) = emojiStatus.content else { return nil }
        self.init(colors: UniqueGiftColors(center: innerColor, edge: outerColor, pattern: patternColor), pattern: .fileId(patternFileId))
    }

    public init?(gift: StarGift.UniqueGift) {
        var colors: UniqueGiftColors?
        var pattern: Pattern?
        for attribute in gift.attributes {
            switch attribute {
            case let .backdrop(_, _, innerColor, outerColor, patternColor, _, _):
                colors = UniqueGiftColors(center: innerColor, edge: outerColor, pattern: patternColor)
            case let .pattern(_, file, _):
                pattern = .file(file)
            default:
                break
            }
        }
        guard let colors = colors else {
            return nil
        }
        self.init(colors: colors, pattern: pattern)
    }
}
