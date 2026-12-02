import Foundation
import TelegramCore
import TelegramContext

extension StarGift.UniqueGift {
    public func link(_ context: (any AccountContextProtocol)) -> String {
        return context.meUrlPrefix + "nft/\(self.title.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "’", with: ""))-\(self.number)"
    }
}

public enum Star_TransactionPurpose : Equatable {
    case payment
    case gift
    case tonGift
    case unavailableGift
    case starGift(gift: StarGift, convertStars: Int64?, text: String?, entities: [MessageTextEntity]?, nameHidden: Bool, savedToProfile: Bool, converted: Bool, fromProfile: Bool, upgraded: Bool, prepaidUpgradeHash: String?, transferStars: Int64?, canExportDate: Int32?, reference: StarGiftReference?, sender: EnginePeer?, saverId: Int64?, canTransferDate: Int32?, canResaleDate: Int32?, dropOriginalDetailsStars: Int64?, canUpgrade: Bool, number: Int32?, isRefunded: Bool, canCraftAt: Int32?, craftChancePermille: Int32?, upgradeStars: Int64?)

    public var isGift: Bool {
        switch self {
        case .gift, .starGift, .unavailableGift, .tonGift:
            return true
        default:
            return false
        }
    }

    public var isUpgraded: Bool {
        switch self {
        case let .starGift(_, _, _, _, _, _, _, _, upgraded, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _):
            return upgraded
        default:
            return false
        }
    }

    public var isRefunded: Bool {
        switch self {
        case let .starGift(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, isRefunded, _, _, _):
            return isRefunded
        default:
            return false
        }
    }

    public var upgradeStars: Int64? {
        switch self {
        case let .starGift(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, upgradeStars):
            return upgradeStars
        default:
            return nil
        }
    }

    public var sender: EnginePeer? {
        switch self {
        case let .starGift(_, _, _, _, _, _, _, _, _, _, _, _, _, sender, _, _, _, _, _, _, _, _, _, _):
            return sender
        default:
            return nil
        }
    }

    public var giftText: String? {
        switch self {
        case let .starGift(_, _, text, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _):
            return text
        default:
            return nil
        }
    }

    public var giftEntities: [MessageTextEntity]? {
        switch self {
        case let .starGift(_, _, _, entities, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _):
            return entities
        default:
            return nil
        }
    }

    public var gift: StarGift? {
        switch self {
        case let .starGift(gift, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _):
            return gift
        default:
            return nil
        }
    }

    public var canUpgrade: Bool {
        switch self {
        case let .starGift(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, canUpgrade, _, _, _, _, _):
            return canUpgrade
        default:
            return false
        }
    }

    public var canCraftAt: Int32? {
        switch self {
        case let .starGift(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, canCraftAt, _, _):
            return canCraftAt
        default:
            return nil
        }
    }

    public var craftChancePermille: Int32? {
        switch self {
        case let .starGift(_, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, craftChancePermille, _):
            return craftChancePermille
        default:
            return nil
        }
    }

    public var reference: StarGiftReference? {
        switch self {
        case let .starGift(_, _, _, _, _, _, _, _, _, _, _, _, reference, _, _, _, _, _, _, _, _, _, _, _):
            return reference
        default:
            return nil
        }
    }
}
