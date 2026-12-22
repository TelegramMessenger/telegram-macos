import Foundation
import Localization

enum L {
    enum call {
        static var recall: String { Localization.translate(key: "Call.Recall", hash: 0x7c3b98280dc91792) }
        static var statusBusy: String { Localization.translate(key: "Call.StatusBusy", hash: 0xab06acba4d4bd017) }
        static var statusEnded: String { Localization.translate(key: "Call.StatusEnded", hash: 0xf16ea027c2c7044c) }
        static var toastWeakNetwork: String { Localization.translate(key: "Call.Toast.WeakNetwork", hash: 0x41afa1a67831c034) }
    }

    enum chat {
        static func groupCallMembers(_ p1: Int) -> String { Localization.translate(key: "Chat.GroupCall.Members_other", pluralHashes: .init(zeroHolder: 0x6b314e4d00c2dda5, zero: 0x091b0fda2bff23dc, one: 0x01168b5480974545, two: 0x8c06f7df3e1d4984, few: 0xb0298446423aa702, many: 0xc147742aa9a91c37, other: 0x5aaa650fc0b96788), [p1]) }
    }

    enum modal {
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum peerCall {
        static func screenE2EInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "PeerCall.Screen.E2E.Info", hash: 0xee14c03d53a37e1d, [p1, p2]) }
    }

    enum voiceOver {
        static var commonAccept: String { Localization.translate(key: "VoiceOver.Common.Accept", hash: 0x7ac3c97f3fd7534a) }
        static var commonCamera: String { Localization.translate(key: "VoiceOver.Common.Camera", hash: 0xdd948a37df84c061) }
        static var commonDecline: String { Localization.translate(key: "VoiceOver.Common.Decline", hash: 0x32ef5f4128c8e9e2) }
        static var commonEndCall: String { Localization.translate(key: "VoiceOver.Common.EndCall", hash: 0x050e2e3fe8cd7be2) }
        static var commonExpand: String { Localization.translate(key: "VoiceOver.Common.Expand", hash: 0xe03d74a2edd97911) }
        static var commonHide: String { Localization.translate(key: "VoiceOver.Common.Hide", hash: 0x6213a2b54d9898ef) }
        static var commonInvite: String { Localization.translate(key: "VoiceOver.Common.Invite", hash: 0x3c836fee2c1b280c) }
        static var commonMute: String { Localization.translate(key: "VoiceOver.Common.Mute", hash: 0x9842d6f6fb72bc0b) }
        static var commonOff: String { Localization.translate(key: "VoiceOver.Common.Off", hash: 0xa810df38600ae06b) }
        static var commonSettings: String { Localization.translate(key: "VoiceOver.Common.Settings", hash: 0x80dde176c354be0f) }
        static var commonShareScreen: String { Localization.translate(key: "VoiceOver.Common.ShareScreen", hash: 0x226a43aa893c508d) }
        static var commonUnmute: String { Localization.translate(key: "VoiceOver.Common.Unmute", hash: 0x5ee547b2d7d04079) }
        static var commonVideo: String { Localization.translate(key: "VoiceOver.Common.Video", hash: 0x8cfd3c0833120ebe) }
    }
}
