import Foundation
import Localization

enum L {
    enum starGift {
        static var craftAnotherGift: String { Localization.translate(key: "StarGift.Craft.AnotherGift", hash: 0x8cb439d9ae9c04d4) }
        static func craftCraftWithName(_ p1: String) -> String { Localization.translate(key: "StarGift.Craft.CraftWithName", hash: 0x50271a3d7154edd8, [p1]) }
        static func craftDescription(_ p1: String, _ p2: String) -> String { Localization.translate(key: "StarGift.Craft.Description", hash: 0x5e0902cbe2d252d8, [p1, p2]) }
        static var craftFailed: String { Localization.translate(key: "StarGift.Craft.Failed", hash: 0xda49af3ca726f72d) }
        static var craftFailedDescription: String { Localization.translate(key: "StarGift.Craft.FailedDescription", hash: 0x1a25ee04ebaafb09) }
        static var craftGiftLost: String { Localization.translate(key: "StarGift.Craft.GiftLost", hash: 0x0aaca767851ecfb0) }
        static func craftGiftsLost(_ p1: Int) -> String { Localization.translate(key: "StarGift.Craft.GiftsLost_other", pluralHashes: .init(zeroHolder: 0x0c42cb7678add7cf, zero: 0xf74f50e5d97da783, one: 0x993432cb38e9aa47, two: 0x6c665611f910cbe0, few: 0x904d5cbb878e53fb, many: 0x0f77fb600a601aeb, other: 0x57cf8e78cda20bce), [p1]) }
        static func craftSuccessChance(_ p1: Int) -> String { Localization.translate(key: "StarGift.Craft.SuccessChance", hash: 0x8b4a3e747098f6df, [p1]) }
        static var craftTitle: String { Localization.translate(key: "StarGift.Craft.Title", hash: 0x4ea47a72160cead8) }
        static func craftViewAllModels(_ p1: String) -> String { Localization.translate(key: "StarGift.Craft.ViewAllModels", hash: 0x487ef0519d95b47d, [p1]) }
    }
}
