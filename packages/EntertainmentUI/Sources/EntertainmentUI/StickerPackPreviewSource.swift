import TelegramCore

extension FeaturedStickerPackItem : @retroactive Equatable {
    public static func == (lhs: FeaturedStickerPackItem, rhs: FeaturedStickerPackItem) -> Bool {
        return lhs.info == rhs.info && lhs.unread == rhs.unread && lhs.topItems == rhs.topItems
    }
}

public enum StickerPackPreviewSource : Hashable {
    case stickers(StickerPackReference)
    case emoji(StickerPackReference)

    public var reference: StickerPackReference {
        switch self {
        case let .stickers(reference):
            return reference
        case let .emoji(reference):
            return reference
        }
    }
}

public enum StickerPackPreviewModalSource {
    case install
    case installGroupEmojiPack
    case removeGroupEmojiPack
}
