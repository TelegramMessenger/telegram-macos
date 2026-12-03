import Foundation
import Localization

enum L {
    enum call {
        static var accept: String { Localization.translate(key: "Call.Accept", hash: 0x860b143bf6888188) }
        static var end: String { Localization.translate(key: "Call.End", hash: 0x081658ea74b554f1) }
        static var mute: String { Localization.translate(key: "Call.Mute", hash: 0xd0bde0a36f71be98) }
        static var recall: String { Localization.translate(key: "Call.Recall", hash: 0x7c3b98280dc91792) }
        static var screen: String { Localization.translate(key: "Call.Screen", hash: 0xb506b794e5bde760) }
        static var statusBusy: String { Localization.translate(key: "Call.StatusBusy", hash: 0xab06acba4d4bd017) }
        static var statusCalling: String { Localization.translate(key: "Call.StatusCalling", hash: 0x3fa75b7e09a27d1a) }
        static func statusCallingAccount(_ p1: String) -> String { Localization.translate(key: "Call.StatusCallingAccount", hash: 0x70333b478ebf9066, [p1]) }
        static var statusConnecting: String { Localization.translate(key: "Call.StatusConnecting", hash: 0x1f1c108e2091aa1a) }
        static var statusEnded: String { Localization.translate(key: "Call.StatusEnded", hash: 0xf16ea027c2c7044c) }
        static var statusFailed: String { Localization.translate(key: "Call.StatusFailed", hash: 0x027a6203f6e23e8e) }
        static var statusGroupCall: String { Localization.translate(key: "Call.Status.GroupCall", hash: 0x01c7937b51bf36d3) }
        static func statusGroupCallAccount(_ p1: String) -> String { Localization.translate(key: "Call.Status.GroupCall.Account", hash: 0xff4ad9438a0bd23c, [p1]) }
        static var statusRequesting: String { Localization.translate(key: "Call.StatusRequesting", hash: 0xe45b4d9a1afe0002) }
        static var statusRinging: String { Localization.translate(key: "Call.StatusRinging", hash: 0x552626449d072a49) }
        static var statusSwitchingToConference: String { Localization.translate(key: "Call.StatusSwitchingToConference", hash: 0x711972c04fe76f4d) }
        static func toastLowBattery(_ p1: String) -> String { Localization.translate(key: "Call.Toast.LowBattery", hash: 0xdf870688f3dfb872, [p1]) }
        static func toastMicroOff(_ p1: String) -> String { Localization.translate(key: "Call.Toast.MicroOff", hash: 0x32e1484004287e11, [p1]) }
        static var toastMicroOffYour: String { Localization.translate(key: "Call.Toast.MicroOff.Your", hash: 0x3537eb19f10ebd95) }
        static var toastWeakNetwork: String { Localization.translate(key: "Call.Toast.WeakNetwork", hash: 0x41afa1a67831c034) }
        static var video: String { Localization.translate(key: "Call.Video", hash: 0x657763eb70cd88d2) }
    }

    enum chat {
        static func groupCallMembers(_ p1: Int) -> String { Localization.translate(key: "Chat.GroupCall.Members_other", pluralHashes: .init(zeroHolder: 0x6b314e4d00c2dda5, zero: 0x091b0fda2bff23dc, one: 0x01168b5480974545, two: 0x8c06f7df3e1d4984, few: 0xb0298446423aa702, many: 0xc147742aa9a91c37, other: 0x5aaa650fc0b96788), [p1]) }
    }

    enum modal {
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum peerCall {
        static var screenE2E: String { Localization.translate(key: "PeerCall.Screen.E2E", hash: 0x09ca2d3fd0936cf3) }
        static func screenE2EInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "PeerCall.Screen.E2E.Info", hash: 0xee14c03d53a37e1d, [p1, p2]) }
    }

    enum voiceOver {
        static var commonAccept: String { Localization.translate(key: "VoiceOver.Common.Accept", hash: 0x7ac3c97f3fd7534a) }
        static var commonCamera: String { Localization.translate(key: "VoiceOver.Common.Camera", hash: 0xdd948a37df84c061) }
        static var commonDecline: String { Localization.translate(key: "VoiceOver.Common.Decline", hash: 0x32ef5f4128c8e9e2) }
        static var commonEndCall: String { Localization.translate(key: "VoiceOver.Common.EndCall", hash: 0x050e2e3fe8cd7be2) }
        static var commonHide: String { Localization.translate(key: "VoiceOver.Common.Hide", hash: 0x6213a2b54d9898ef) }
        static var commonInvite: String { Localization.translate(key: "VoiceOver.Common.Invite", hash: 0x3c836fee2c1b280c) }
        static var commonMute: String { Localization.translate(key: "VoiceOver.Common.Mute", hash: 0x9842d6f6fb72bc0b) }
        static var commonOff: String { Localization.translate(key: "VoiceOver.Common.Off", hash: 0xa810df38600ae06b) }
        static var commonOn: String { Localization.translate(key: "VoiceOver.Common.On", hash: 0x4516f3981bccf82d) }
        static var commonSettings: String { Localization.translate(key: "VoiceOver.Common.Settings", hash: 0x80dde176c354be0f) }
        static var commonShareScreen: String { Localization.translate(key: "VoiceOver.Common.ShareScreen", hash: 0x226a43aa893c508d) }
        static var commonUnmute: String { Localization.translate(key: "VoiceOver.Common.Unmute", hash: 0x5ee547b2d7d04079) }
    }
}
