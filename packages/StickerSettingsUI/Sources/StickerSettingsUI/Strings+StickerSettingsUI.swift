import Foundation
import Localization

enum L {
    enum archivedStickers {
        static var description: String { Localization.translate(key: "ArchivedStickers.Description", hash: 0x4610d01ce409eb93) }
        static var empty: String { Localization.translate(key: "ArchivedStickers.Empty", hash: 0x65fdce9d53e2ca0e) }
    }

    enum chat {
        static var confirmActionUndonable: String { Localization.translate(key: "Chat.Confirm.ActionUndonable", hash: 0x1360512684cf869b) }
    }

    enum customEmoji {
        static var info: String { Localization.translate(key: "CustomEmoji.Info", hash: 0x2d6dcc26070a9fc4) }
        static var removeConfirm: String { Localization.translate(key: "CustomEmoji.Remove.Confirm", hash: 0xa77cf73a83a1756b) }
        static var suggest: String { Localization.translate(key: "CustomEmoji.Suggest", hash: 0xc1150fe7ec3b0446) }
    }

    enum customReaction {
        static var premiumAlert: String { Localization.translate(key: "CustomReaction.PremiumAlert", hash: 0xf714dd7e3e031eb4) }
    }

    enum installedStickers {
        static var archived: String { Localization.translate(key: "InstalledStickers.Archived", hash: 0x22bda2039edf8bb9) }
        static var customEmoji: String { Localization.translate(key: "InstalledStickers.CustomEmoji", hash: 0x9eb21e29e6c5325c) }
        static var descrpiption: String { Localization.translate(key: "InstalledStickers.Descrpiption", hash: 0xc8acf6dc812ddbc4) }
        static var dynamicPackOrder: String { Localization.translate(key: "InstalledStickers.DynamicPackOrder", hash: 0x826935fa2a0e02f4) }
        static var dynamicPackOrderInfo: String { Localization.translate(key: "InstalledStickers.DynamicPackOrderInfo", hash: 0x86a21dcbc7d2bae2) }
        static var loopAnimated: String { Localization.translate(key: "InstalledStickers.LoopAnimated", hash: 0x4b50896ca3df292f) }
        static var packsTitle: String { Localization.translate(key: "InstalledStickers.PacksTitle", hash: 0xe744ff79c25bb196) }
        static var removeDelete: String { Localization.translate(key: "InstalledStickers.Remove.Delete", hash: 0x4be584a35f4d1353) }
        static var removeDescription: String { Localization.translate(key: "InstalledStickers.Remove.Description", hash: 0xac659ccafc73cc76) }
        static var tranding: String { Localization.translate(key: "InstalledStickers.Tranding", hash: 0x934f7bf3cfd2bee9) }
    }

    enum reaction {
        static var settingsQuickTitle: String { Localization.translate(key: "Reaction.Settings.Quick.Title", hash: 0x1c37265264332ceb) }
    }

    enum stickers {
        static func setCount1(_ p1: Int) -> String { Localization.translate(key: "Stickers.Set.Count1_other", pluralHashes: .init(zeroHolder: 0xf14e03d64975bed3, zero: 0xa3aede7401185fb6, one: 0x4cf92f59118a9ade, two: 0xb5c4db7d37d28116, few: 0x0c3341695a3f2b5a, many: 0x933681a794665a75, other: 0xf2c5af6707c5e06e), [p1]) }
        static var suggestAdded: String { Localization.translate(key: "Stickers.SuggestAdded", hash: 0xdf0f8f2fe6442aca) }
        static var suggestAll: String { Localization.translate(key: "Stickers.SuggestAll", hash: 0xfe5af0dbe75e0b0a) }
        static var suggestNone: String { Localization.translate(key: "Stickers.SuggestNone", hash: 0x6a8c86500ed345e3) }
        static var suggestStickers: String { Localization.translate(key: "Stickers.SuggestStickers", hash: 0x75dfb2a07ef6e5cb) }
    }

    enum telegram {
        static var archivedStickerPacksController: String { Localization.translate(key: "Telegram.ArchivedStickerPacksController", hash: 0x38f6931cc2966a02) }
        static var featuredStickerPacksController: String { Localization.translate(key: "Telegram.FeaturedStickerPacksController", hash: 0x99d2c13aa71e57a7) }
        static var installedStickerPacksController: String { Localization.translate(key: "Telegram.InstalledStickerPacksController", hash: 0xb1e722cb9d208ff2) }
    }

    enum voiceOver {
        static var commonAdd: String { Localization.translate(key: "VoiceOver.Common.Add", hash: 0xd5d021055423d118) }
        static var commonReactions: String { Localization.translate(key: "VoiceOver.Common.Reactions", hash: 0xa0cff9c4ce82d89d) }
        static var commonRemove: String { Localization.translate(key: "VoiceOver.Common.Remove", hash: 0x172e8d144f9c0052) }
    }
}
