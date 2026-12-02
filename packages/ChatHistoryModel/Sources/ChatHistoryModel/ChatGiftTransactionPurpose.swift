import TelegramCore

public enum ChatGiftTransactionPurpose {
    case payment
    case gift
    case tonGift
    case starGift(ChatStarGiftDetails)
}

public struct ChatStarGiftDetails {
    public let gift: StarGift
    public let convertStars: Int64?
    public let text: String?
    public let entities: [MessageTextEntity]?
    public let nameHidden: Bool
    public let savedToProfile: Bool
    public let converted: Bool
    public let upgraded: Bool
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
        gift: StarGift,
        convertStars: Int64? = nil,
        text: String? = nil,
        entities: [MessageTextEntity]? = nil,
        nameHidden: Bool = false,
        savedToProfile: Bool,
        converted: Bool = false,
        upgraded: Bool = false,
        transferStars: Int64? = nil,
        canExportDate: Int32? = nil,
        reference: StarGiftReference?,
        sender: EnginePeer? = nil,
        saverId: Int64? = nil,
        canTransferDate: Int32? = nil,
        canResaleDate: Int32? = nil,
        dropOriginalDetailsStars: Int64? = nil,
        canUpgrade: Bool = false,
        number: Int32? = nil,
        isRefunded: Bool = false,
        canCraftAt: Int32? = nil,
        craftChancePermille: Int32? = nil,
        upgradeStars: Int64? = nil
    ) {
        self.gift = gift
        self.convertStars = convertStars
        self.text = text
        self.entities = entities
        self.nameHidden = nameHidden
        self.savedToProfile = savedToProfile
        self.converted = converted
        self.upgraded = upgraded
        self.transferStars = transferStars
        self.canExportDate = canExportDate
        self.reference = reference
        self.sender = sender
        self.saverId = saverId
        self.canTransferDate = canTransferDate
        self.canResaleDate = canResaleDate
        self.dropOriginalDetailsStars = dropOriginalDetailsStars
        self.canUpgrade = canUpgrade
        self.number = number
        self.isRefunded = isRefunded
        self.canCraftAt = canCraftAt
        self.craftChancePermille = craftChancePermille
        self.upgradeStars = upgradeStars
    }
}
