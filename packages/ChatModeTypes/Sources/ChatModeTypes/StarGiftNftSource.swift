import TelegramCore

public enum StarGiftNftSource: Equatable {
    case preview(EnginePeer, StarGiftUpgradePreview)
    case previewWear(EnginePeer, StarGift.UniqueGift)
    case upgrade(EnginePeer, StarGiftUpgradePreview, StarGiftReference)
    case giftUpgrade(EnginePeer, StarGiftUpgradePreview, prepaidUpgradeHash: String)
    case quickLook(EnginePeer?, StarGift.UniqueGift)
    case craftSuccess(StarGift.UniqueGift)

    public var attributes: [StarGift.UniqueGift.Attribute] {
        switch self {
        case let .preview(_, preview), let .upgrade(_, preview, _), let .giftUpgrade(_, preview, _):
            return preview.attributes
        case let .quickLook(_, gift), let .craftSuccess(gift), let .previewWear(_, gift):
            return gift.attributes
        }
    }

    public var isQuickLook: Bool {
        switch self {
        case .quickLook, .craftSuccess:
            return true
        default:
            return false
        }
    }

    public var peer: EnginePeer? {
        switch self {
        case let .preview(peer, _), let .previewWear(peer, _), let .upgrade(peer, _, _), let .giftUpgrade(peer, _, _):
            return peer
        case let .quickLook(peer, _):
            return peer
        case .craftSuccess:
            return nil
        }
    }

    public var isWearing: Bool {
        if case .previewWear = self { return true }
        return false
    }
}
