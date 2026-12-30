import Colors; import FoundationUtils
import PlatformServices
import TelegramCore
import TelegramTheme
import InputDataUI
import CurrencyFormat
import LoomCore
import LoomUI
import LoomTelegram

extension StarGift.UniqueGift.Attribute.Rarity {
    fileprivate var badge: (text: String, color: PlatformColor?) {
        switch self {
        case let .permille(value):
            let isWhole = value > 0 && value % 10 == 0
            let percent = String(format: isWhole ? "%.0f%%" : "%.1f%%", locale: SystemLanguage.formats, Double(max(value, 1)) / 10)
            return (value == 0 ? "<" + percent : percent, nil)
        case .rare:
            return (L.gift.uniqueRarityRare, PlatformColor(0x25A3B9))
        case .epic:
            return (L.gift.uniqueRarityEpic, PlatformColor(0xAF52DE))
        case .legendary:
            return (L.gift.uniqueRarityLegendary, PlatformColor(0xD57E32))
        case .uncommon:
            return (L.gift.uniqueRarityUncommon, PlatformColor(0x22B447))
        }
    }

    public var badgeText: String { badge.text }
    public var badgeColor: PlatformColor? { badge.color }
}

extension ProfileGiftsContext.State.StarGift {
    public static func placeholder(gift: StarGift.UniqueGift, reference: StarGiftReference? = nil) -> ProfileGiftsContext.State.StarGift {
        return .init(gift: .unique(gift), reference: reference, fromPeer: nil, date: 0, text: nil, entities: nil, nameHidden: false, savedToProfile: false, pinnedToTop: false, convertStars: nil, canUpgrade: false, canExportDate: nil, upgradeStars: nil, transferStars: nil, canTransferDate: nil, canResaleDate: nil, collectionIds: nil, prepaidUpgradeHash: nil, upgradeSeparate: false, dropOriginalDetailsStars: nil, number: nil, isRefunded: false, canCraftAt: nil)
    }
}

extension StarGift.UniqueGift.Attribute {
    fileprivate var details: (name: String, file: TelegramMediaFile?, rarity: Rarity, heading: (id: String, title: () -> String)?) {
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
        guard case let (name, _, rarity, kind?) = attribute.details else { return nil }
        let badge = rarity.badge
        return .init(title: kind.title(), value: name, badge: .init(text: badge.text, color: badge.color))
    }

    if let valueAmount = unique.valueAmount, let currency = unique.valueCurrency, includeValue {
        rows.append(.init(title: L.starGift.valueRowLabel, value: formatCurrencyAmount(valueAmount, currency: currency)))
    }
    return rows
}

public struct GiftPinnedInfo: Equatable {
    public var pinnedInfo: Bool
    public var reference: StarGiftReference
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

func collectibleRibbonHex(edge: Int32) -> [String] {
    let outer = theme.contentFilter.apply(PlatformColor(UInt32(bitPattern: edge) & 0xffffff))
    return GiftRibbonPalette.collectible(outer: outer).map { LoomColorHex.clampedSRGB($0) }
}
