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
        public let transferStars: Int64?
        public let canExportDate: Int32?
        public let reference: StarGiftReference?
        public let sender: EnginePeer?
        public let saverId: Int64?
        public let canTransferDate: Int32?
        public let canResaleDate: Int32?
        public let dropOriginalDetailsStars: Int64?
        public let canUpgrade: Bool
        public let number: Int32?
        public let isRefunded: Bool
        public let canCraftAt: Int32?
        public let craftChancePermille: Int32?
        public let upgradeStars: Int64?

        public init(
            gift: StarGift, convertStars: Int64? = nil, text: String? = nil, entities: [MessageTextEntity]? = nil,
            nameHidden: Bool = false, savedToProfile: Bool = false, converted: Bool = false, fromProfile: Bool = false, upgraded: Bool = false,
            prepaidUpgradeHash: String? = nil, transferStars: Int64? = nil, canExportDate: Int32? = nil, reference: StarGiftReference? = nil,
            sender: EnginePeer? = nil, saverId: Int64? = nil, canTransferDate: Int32? = nil, canResaleDate: Int32? = nil, dropOriginalDetailsStars: Int64? = nil,
            canUpgrade: Bool = false, number: Int32? = nil, isRefunded: Bool = false, canCraftAt: Int32? = nil, craftChancePermille: Int32? = nil, upgradeStars: Int64? = nil
        ) {
            (self.gift, self.convertStars, self.text, self.entities) = (gift, convertStars, text, entities)
            (self.nameHidden, self.savedToProfile, self.converted, self.fromProfile, self.upgraded) = (nameHidden, savedToProfile, converted, fromProfile, upgraded)
            (self.prepaidUpgradeHash, self.transferStars, self.canExportDate, self.reference) = (prepaidUpgradeHash, transferStars, canExportDate, reference)
            (self.sender, self.saverId, self.canTransferDate, self.canResaleDate) = (sender, saverId, canTransferDate, canResaleDate)
            (self.dropOriginalDetailsStars, self.canUpgrade, self.number, self.isRefunded) = (dropOriginalDetailsStars, canUpgrade, number, isRefunded)
            (self.canCraftAt, self.craftChancePermille, self.upgradeStars) = (canCraftAt, craftChancePermille, upgradeStars)
        }
    }

    case payment
    case gift
    case tonGift
    case unavailableGift
    case starGift(GiftDetails)

    public var giftDetails: GiftDetails? {
        guard case let .starGift(details) = self else { return nil }
        return details
    }
}
