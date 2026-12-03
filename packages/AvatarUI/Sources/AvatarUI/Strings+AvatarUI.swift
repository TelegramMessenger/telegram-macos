import Foundation
import Localization

enum L {
    enum chat {
        static func sendAsChannel(_ p1: Int) -> String { Localization.translate(key: "Chat.SendAs.Channel_other", pluralHashes: .init(zeroHolder: 0xa3138eede78fd60f, zero: 0x8d9aac3c375353fb, one: 0x9821e71320dd0924, two: 0x4c2e5860c42e6552, few: 0x91ee40455f3a7d64, many: 0x547d914a0096ee98, other: 0xf2f3a0a4ff2864ab), [p1]) }
        static func sendAsGroup(_ p1: Int) -> String { Localization.translate(key: "Chat.SendAs.Group_other", pluralHashes: .init(zeroHolder: 0xca7029993fd2a502, zero: 0xf55f0e05752ffb10, one: 0x72bf07834e09cd69, two: 0x4fb5b0e5d2c493cd, few: 0x74fd276c91b24694, many: 0x75da70b62ce86c4e, other: 0xa588ce1c9cf887e2), [p1]) }
        static var sendAsPersonalAccount: String { Localization.translate(key: "Chat.SendAs.PersonalAccount", hash: 0xe45ab4389d884b39) }
    }

    enum peer {
        static var statusChannel: String { Localization.translate(key: "Peer.Status.channel", hash: 0xadae555405160567) }
        static var statusGroup: String { Localization.translate(key: "Peer.Status.group", hash: 0x91ac907c01486bac) }
    }
}
