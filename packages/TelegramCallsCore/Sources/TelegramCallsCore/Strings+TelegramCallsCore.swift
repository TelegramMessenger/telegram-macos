import Foundation
import Localization

enum L {
    enum call {
        static var statusBusy: String { Localization.translate(key: "Call.StatusBusy", hash: 0xab06acba4d4bd017) }
        static var statusCalling: String { Localization.translate(key: "Call.StatusCalling", hash: 0x3fa75b7e09a27d1a) }
        static func statusCallingAccount(_ p1: String) -> String { Localization.translate(key: "Call.StatusCallingAccount", hash: 0x70333b478ebf9066, [p1]) }
        static var statusConnecting: String { Localization.translate(key: "Call.StatusConnecting", hash: 0x1f1c108e2091aa1a) }
        static var statusEnded: String { Localization.translate(key: "Call.StatusEnded", hash: 0xf16ea027c2c7044c) }
        static var statusFailed: String { Localization.translate(key: "Call.StatusFailed", hash: 0x027a6203f6e23e8e) }
        static var statusRequesting: String { Localization.translate(key: "Call.StatusRequesting", hash: 0xe45b4d9a1afe0002) }
        static var statusRinging: String { Localization.translate(key: "Call.StatusRinging", hash: 0x552626449d072a49) }
    }

    enum modal {
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum requestAcces {
        static var errorConirmSettings: String { Localization.translate(key: "RequestAcces.Error.Conirm.Settings", hash: 0x5275074c351b6b24) }
        static var errorHaveNotAccessCall: String { Localization.translate(key: "RequestAcces.Error.HaveNotAccess.Call", hash: 0xd17e5d5514140331) }
    }

    enum voiceChat {
        static var anonymousDisabledAlertText: String { Localization.translate(key: "VoiceChat.AnonymousDisabledAlertText", hash: 0xeee5cd563c6e94b6) }
        static var joinErrorTooMany: String { Localization.translate(key: "VoiceChat.Join.Error.TooMany", hash: 0x874c30e049afdb08) }
    }
}
