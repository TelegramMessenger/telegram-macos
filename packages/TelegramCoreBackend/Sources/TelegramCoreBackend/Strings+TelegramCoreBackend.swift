import Foundation
import Localization

enum L {
    enum bot {
        static func invitePickerRecipientLimit(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Bot.InvitePicker.RecipientLimit_other", pluralHashes: .init(zeroHolder: 0xef8c41acef6f64d7, zero: 0xa1fee0c24d3aad8d, one: 0x2c3128bfd526652e, two: 0x05180121b3981f5e, few: 0x552d10fc33da8dcd, many: 0x91419f1442aa3c46, other: 0x55e06cd85cc3aac9), [p1, p2]) }
        static func invitePickerTooManyUsers(_ p1: Int) -> String { Localization.translate(key: "Bot.InvitePicker.TooManyUsers_other", pluralHashes: .init(zeroHolder: 0xe8c945678e108e63, zero: 0x242f6b6541968cce, one: 0xab533077c98be3c8, two: 0x2456ec1f27a9830d, few: 0xae846c198b750d86, many: 0xe17f535a32f49cd9, other: 0x533ac621a48ae8f2), [p1]) }
    }

    enum peer {
        static func activityChatChoosingSticker(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.Chat.ChoosingSticker", hash: 0xca158e40949d3106, [p1]) }
        static func activityChatEnjoyingAnimations(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Peer.Activity.Chat.EnjoyingAnimations", hash: 0xf924ebc0dc72623a, [p1, p2]) }
        static func activityChatMultiChoosingSticker1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Peer.Activity.Chat.Multi.ChoosingSticker1", hash: 0xe06e9d024ae6edfb, [p1, p2]) }
        static func activityChatMultiPlayingGame1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Peer.Activity.Chat.Multi.PlayingGame1", hash: 0xc14c8195fad4bc1d, [p1, p2]) }
        static func activityChatMultiRecordingAudio1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Peer.Activity.Chat.Multi.RecordingAudio1", hash: 0xe0a831245cb99403, [p1, p2]) }
        static func activityChatMultiRecordingVideo1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Peer.Activity.Chat.Multi.RecordingVideo1", hash: 0x05121fcf6e7772a0, [p1, p2]) }
        static func activityChatMultiSendingFile1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Peer.Activity.Chat.Multi.SendingFile1", hash: 0x28dbd3cb52dc1323, [p1, p2]) }
        static func activityChatMultiSendingPhoto1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Peer.Activity.Chat.Multi.SendingPhoto1", hash: 0x120c41c48babf4cb, [p1, p2]) }
        static func activityChatMultiSendingVideo1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Peer.Activity.Chat.Multi.SendingVideo1", hash: 0x71a77ba037363354, [p1, p2]) }
        static func activityChatMultiTypingText1(_ p1: String, _ p2: Int) -> String { Localization.translate(key: "Peer.Activity.Chat.Multi.TypingText1", hash: 0x957ce304f8799867, [p1, p2]) }
        static func activityChatPlayingGame(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.Chat.PlayingGame", hash: 0x0e618449a93ce33d, [p1]) }
        static func activityChatRecordingAudio(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.Chat.RecordingAudio", hash: 0xcf27d2de3f6ee4b6, [p1]) }
        static func activityChatRecordingVideo(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.Chat.RecordingVideo", hash: 0xece5079452e43cd1, [p1]) }
        static func activityChatSendingFile(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.Chat.SendingFile", hash: 0x88719a291f33eab3, [p1]) }
        static func activityChatSendingPhoto(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.Chat.SendingPhoto", hash: 0x4abe199dea3b3e19, [p1]) }
        static func activityChatSendingVideo(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.Chat.SendingVideo", hash: 0x5b7dcdc890a4601a, [p1]) }
        static func activityChatTypingText(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.Chat.TypingText", hash: 0xb141478b9fa7016c, [p1]) }
        static var activityUserChoosingSticker: String { Localization.translate(key: "Peer.Activity.User.ChoosingSticker", hash: 0xa4ed8d3702a8a3db) }
        static func activityUserEnjoyingAnimations(_ p1: String) -> String { Localization.translate(key: "Peer.Activity.User.EnjoyingAnimations", hash: 0x3ea9a6634bf06566, [p1]) }
        static var activityUserPlayingGame: String { Localization.translate(key: "Peer.Activity.User.PlayingGame", hash: 0x8b53e6f783fbbd3d) }
        static var activityUserRecordingAudio: String { Localization.translate(key: "Peer.Activity.User.RecordingAudio", hash: 0xf146038802b12a23) }
        static var activityUserRecordingVideo: String { Localization.translate(key: "Peer.Activity.User.RecordingVideo", hash: 0xe6945299bbb6dd71) }
        static var activityUserSendingFile: String { Localization.translate(key: "Peer.Activity.User.SendingFile", hash: 0x310b88e7112f7851) }
        static var activityUserSendingPhoto: String { Localization.translate(key: "Peer.Activity.User.SendingPhoto", hash: 0xed419aff3ac87090) }
        static var activityUserSendingVideo: String { Localization.translate(key: "Peer.Activity.User.SendingVideo", hash: 0x779f3189dd304009) }
        static var activityUserTypingText: String { Localization.translate(key: "Peer.Activity.User.TypingText", hash: 0x06cd63287f26756d) }
    }
}
