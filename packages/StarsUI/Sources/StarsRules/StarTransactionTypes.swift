import LoomCore
import TelegramCore

public enum Star_TransactionPurpose: Equatable {
    public struct GiftDetails: Equatable {
        public let gift: StarGift
        public var giftTitle: String { gift.title }
        public let convertStars: Int64?
        public let text: String?
        public let entities: [MessageTextEntity]?
        public let nameHidden: Bool
        public let savedToProfile: Bool
        public let converted: Bool
        public let fromProfile: Bool
        public let upgraded: Bool
        public let prepaidUpgradeHash: String?
        package let transferStars: Int64?
        package let canExportDate: Int32?
        package let reference: StarGiftReference?
        public let sender: EnginePeer?
        package let saverId: Int64?
        package let canTransferDate: Int32?
        package let canResaleDate: Int32?
        public let dropOriginalDetailsStars: Int64?
        public let canUpgrade: Bool
        public let number: Int32?
        public let isRefunded: Bool
        package let canCraftAt: Int32?
        package let craftChancePermille: Int32?
        public let upgradeStars: Int64?
    }

    case payment
    case gift
    case tonGift
    case unavailableGift
    case starGift(GiftDetails)

    public static func starGift(
        gift: StarGift, convertStars: Int64?, text: String?, entities: [MessageTextEntity]?,
        nameHidden: Bool, savedToProfile: Bool, converted: Bool, fromProfile: Bool, upgraded: Bool,
        prepaidUpgradeHash: String?, transferStars: Int64?, canExportDate: Int32?, reference: StarGiftReference?,
        sender: EnginePeer?, saverId: Int64?, canTransferDate: Int32?, canResaleDate: Int32?, dropOriginalDetailsStars: Int64?,
        canUpgrade: Bool, number: Int32?, isRefunded: Bool, canCraftAt: Int32?, craftChancePermille: Int32?, upgradeStars: Int64?
    ) -> Self {
        .starGift(GiftDetails(
            gift: gift, convertStars: convertStars, text: text, entities: entities,
            nameHidden: nameHidden, savedToProfile: savedToProfile, converted: converted, fromProfile: fromProfile,
            upgraded: upgraded, prepaidUpgradeHash: prepaidUpgradeHash, transferStars: transferStars,
            canExportDate: canExportDate, reference: reference, sender: sender, saverId: saverId,
            canTransferDate: canTransferDate, canResaleDate: canResaleDate, dropOriginalDetailsStars: dropOriginalDetailsStars,
            canUpgrade: canUpgrade, number: number, isRefunded: isRefunded, canCraftAt: canCraftAt,
            craftChancePermille: craftChancePermille, upgradeStars: upgradeStars
        ))
    }

    package var giftDetails: GiftDetails? {
        guard case let .starGift(details) = self else { return nil }
        return details
    }
}

extension StarGift.UniqueGift {
    package var loomRecord: Value {
        var backdrop: Value = .null
        var patternId: Int64 = 0
        var sticker: Value = .null
        var attributes: [Value] = []
        for attribute in self.attributes {
            switch attribute {
            case let .model(name, file, rarity, _):
                if case .null = sticker { sticker = .string("sticker:\(file.fileId.id)") }
                attributes.append(giftAttribute("model", name, rarity))
            case let .pattern(name, file, rarity):
                patternId = file.fileId.id
                attributes.append(giftAttribute("pattern", name, rarity))
            case let .backdrop(name, _, innerColor, outerColor, patternColor, _, rarity):
                backdrop = .record([
                    "center": rgb(innerColor), "edge": rgb(outerColor), "pattern": rgb(patternColor),
                ])
                attributes.append(giftAttribute("backdrop", name, rarity))
            case .originalInfo: break
            }
        }
        if case var .record(fields) = backdrop {
            fields["patternId"] = .string(String(patternId))
            backdrop = .record(fields)
        }
        let value = valueAmount.flatMap { amount in valueCurrency.map { Value.record(["amount": .int(Int(amount)), "currency": .string($0)]) } }
        return .record([
            "slug": .string(self.slug),
            "name": .string(self.title),
            "number": .int(Int(self.number)),
            "sticker": sticker,
            "backdrop": backdrop,
            "attributes": .list(attributes),
            "value": value ?? .null,
        ])
    }

    private func rgb(_ color: Int32) -> Value {
        .int(Int(UInt32(bitPattern: color) & 0xffffff))
    }

    private func giftAttribute(_ id: String, _ name: String, _ rarity: StarGift.UniqueGift.Attribute.Rarity) -> Value {
        let value: Value
        switch rarity {
        case let .permille(permille): value = .int(Int(permille))
        case .uncommon: value = "uncommon"
        case .rare: value = "rare"
        case .epic: value = "epic"
        case .legendary: value = "legendary"
        }
        return .record(["id": .string(id), "value": .string(name), "rarity": value])
    }
}
