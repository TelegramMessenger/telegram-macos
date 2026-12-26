import Foundation
import Localization

enum L {
    enum bot {
        static func invitePickerRecipientLimit(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Bot.InvitePicker.RecipientLimit_other", pluralHashes: .init(zeroHolder: 0xef8c41acef6f64d7, zero: 0xa1fee0c24d3aad8d, one: 0x2c3128bfd526652e, two: 0x05180121b3981f5e, few: 0x552d10fc33da8dcd, many: 0x91419f1442aa3c46, other: 0x55e06cd85cc3aac9), [p1, p2]) }
        static func invitePickerTooManyUsers(_ p1: Int) -> String { Localization.translate(key: "Bot.InvitePicker.TooManyUsers_other", pluralHashes: .init(zeroHolder: 0xe8c945678e108e63, zero: 0x242f6b6541968cce, one: 0xab533077c98be3c8, two: 0x2456ec1f27a9830d, few: 0xae846c198b750d86, many: 0xe17f535a32f49cd9, other: 0x533ac621a48ae8f2), [p1]) }
    }
}
