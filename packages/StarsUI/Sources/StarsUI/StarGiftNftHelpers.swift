import Colors; import FoundationUtils
import TelegramCore
import Postbox
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import TelegramMedia
import CurrencyFormat
import LoomCore
import LoomUI
import LoomTelegram

extension StarGift.UniqueGift.Attribute.Rarity {
    public var badgeText: String {
        switch self {
        case let .permille(value):
            if value == 0 {
                return "<0.1%"
            }
            let percent = Double(value) / 10.0
            if percent.truncatingRemainder(dividingBy: 1) == 0 {
                return "\(Int(percent))%"
            } else {
                return String(format: "%.1f%%", percent)
            }
        case .rare:
            return L.gift.uniqueRarityRare
        case .epic:
            return L.gift.uniqueRarityEpic
        case .legendary:
            return L.gift.uniqueRarityLegendary
        case .uncommon:
            return L.gift.uniqueRarityUncommon
        }
    }

    public var badgeColor: PlatformColor? {
        switch self {
        case .permille:
            return nil
        case .rare:
            return PlatformColor(0x25A3B9)
        case .epic:
            return PlatformColor(0xAF52DE)
        case .legendary:
            return PlatformColor(0xD57E32)
        case .uncommon:
            return PlatformColor(0x22B447)
        }
    }
}

extension ProfileGiftsContext.State.StarGift {
    public static func placeholder(gift: StarGift.UniqueGift, reference: StarGiftReference? = nil) -> ProfileGiftsContext.State.StarGift {
        return .init(gift: .unique(gift), reference: reference, fromPeer: nil, date: 0, text: nil, entities: nil, nameHidden: false, savedToProfile: false, pinnedToTop: false, convertStars: nil, canUpgrade: false, canExportDate: nil, upgradeStars: nil, transferStars: nil, canTransferDate: nil, canResaleDate: nil, collectionIds: nil, prepaidUpgradeHash: nil, upgradeSeparate: false, dropOriginalDetailsStars: nil, number: nil, isRefunded: false, canCraftAt: nil)
    }
}

extension StarGift.UniqueGift {
    public func resellStars(_ context: (any AccountContextProtocol)) -> CurrencyAmount? {
        if let value = self.resellAmounts?.first(where: { $0.currency == .stars }) {
            return value
        } else if let ton = self.resellAmounts?.first(where: { $0.currency == .ton }) {
            let usdRate = context.appConfiguration.getGeneralValueDouble("ton_usd_rate", orElse: 3)
            let tons = Double(ton.amount.value) / 1_000_000_000
            let usdAmount = tons * usdRate
            return .init(amount: .init(value: Int64(usdAmount / 0.013), nanos: 0), currency: .stars)
        } else {
            return nil
        }
    }

    public var resell: CurrencyAmount? {
        return self.resellAmounts?.first(where: { $0.currency == (resellForTonOnly ? .ton : .stars) })
    }

    public func resell(_ currency: CurrencyAmount.Currency) -> CurrencyAmount? {
        return self.resellAmounts?.first(where: { $0.currency == currency })
    }
}

extension StarGift.UniqueGift.Attribute {
    private var details: (name: String, file: TelegramMediaFile?, rarity: Rarity, heading: (id: String, title: () -> String)?) {
        switch self {
        case let .model(name, file, rarity, _): return (name, file, rarity, ("model", { L.gift.uniqueModel }))
        case let .pattern(name, file, rarity): return (name, file, rarity, ("pattern", { L.gift.uniqueSymbol }))
        case let .backdrop(name, _, _, _, _, _, rarity): return (name, nil, rarity, ("backdrop", { L.gift.uniqueBackdrop }))
        case .originalInfo: return ("", nil, .permille(0), nil)
        }
    }

    public var name: String { details.name }
    public var file: TelegramMediaFile? { details.file }
    public var rarity: Rarity { details.rarity }
    var tableHeading: (id: String, title: () -> String)? { details.heading }
}

public func makeStarGiftAttributesFooter(gift: StarGift.UniqueGift, includeValue: Bool = true) -> ModalAlertData.Footer {
    .table(id: "footer", rows: transferAttributeRows(gift: gift, includeValue: includeValue))
}

func transferAttributeRows(gift unique: StarGift.UniqueGift, includeValue: Bool) -> [ModalAlertData.TableRow] {
    var rows = unique.attributes.compactMap { attribute -> ModalAlertData.TableRow? in
        guard let kind = attribute.tableHeading else { return nil }
        let rarity = attribute.rarity
        return .init(title: kind.title(), value: attribute.name, badge: .init(text: rarity.badgeText, color: rarity.badgeColor))
    }

    if let valueAmount = unique.valueAmount, let currency = unique.valueCurrency, includeValue {
        rows.append(.init(title: L.starGift.valueRowLabel, value: formatCurrencyAmount(valueAmount, currency: currency)))
    }
    return rows
}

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

public struct GiftPinnedInfo: Equatable {
    public var pinnedInfo: Bool
    public var reference: StarGiftReference
    public init(pinnedInfo: Bool, reference: StarGiftReference) {
        self.pinnedInfo = pinnedInfo
        self.reference = reference
    }
}

func giftAuthorMenuItems(title: String, username: String?, about: EnginePeerCachedInfoItem<String?>, avatar: ContextMenuItem?, open: @escaping () -> Void) -> [ContextMenuItem] {
    let bio: String?
    if case let .known(text) = about { bio = text } else { bio = nil }
    let data: Value = .record(["name": .string(title), "username": username.map(Value.string) ?? .null,
                               "avatar": .bool(avatar != nil), "bio": bio.map(Value.string) ?? .null])
    return LoomMenuHost.items("gift.author.menu", bundle: .module, data: data, custom: { _ in
        avatar.map { [$0] } ?? []
    }) { if $0.text == "open" { open() } }
}

enum StarGiftLoomFormat {
    static func hex(_ color: PlatformColor) -> String {
        LoomColorHex.clampedSRGB(color)
    }

}

func collectibleRibbonHex(edge: Int32) -> [String] {
    let outer = theme.contentFilter.apply(PlatformColor(UInt32(bitPattern: edge) & 0xffffff))
    return GiftRibbonPalette.collectible(outer: outer).map(StarGiftLoomFormat.hex)
}
