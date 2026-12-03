import Foundation
import Localization

enum L {
    enum alert {
        static var cancel: String { Localization.translate(key: "Alert.Cancel", hash: 0x3ba0fae77bb80253) }
        static var ok: String { Localization.translate(key: "Alert.OK", hash: 0xf1b518821c25c9c1) }
    }

    enum chat {
        static var messageDeleteForAll: String { Localization.translate(key: "Chat.Message.DeleteForAll", hash: 0x4fb2d4e6d24e810e) }
        static func messageDeleteForMeAndPerson(_ p1: String) -> String { Localization.translate(key: "Chat.Message.DeleteForMeAndPerson", hash: 0x90c44c9fcff1f2ae, [p1]) }
    }

    enum context {
        static var copyPaidMediaRestricted: String { Localization.translate(key: "Context.CopyPaidMedia.Restricted", hash: 0xd1de4482bec71f95) }
    }

    enum copyRestricted {
        static var channel: String { Localization.translate(key: "CopyRestricted.Channel", hash: 0x5c1ef280629e328f) }
        static var chat: String { Localization.translate(key: "CopyRestricted.Chat", hash: 0x2842cca075dd6a58) }
        static var group: String { Localization.translate(key: "CopyRestricted.Group", hash: 0x790db0039f35e3df) }
    }

    enum lockdown {
        static var blockedDestructiveActions: String { Localization.translate(key: "Lockdown.Blocked.DestructiveActions", hash: 0x1b0a53df01adf11b) }
        static var confirmationSlideToConfirm: String { Localization.translate(key: "Lockdown.Confirmation.SlideToConfirm", hash: 0x64d9d71d292b6689) }
        static var confirmationSliderAccessibilityHelp: String { Localization.translate(key: "Lockdown.Confirmation.SliderAccessibilityHelp", hash: 0x4174ff4f7b4b182b) }
    }

    enum modal {
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum peerHistory {
        static var alertsClearHistoryForEveryone: String { Localization.translate(key: "PeerHistory.Alerts.ClearHistoryForEveryone", hash: 0x55159683e58fc35e) }
        static var alertsClearHistoryForMe: String { Localization.translate(key: "PeerHistory.Alerts.ClearHistoryForMe", hash: 0x28a5cc8eeffb4d09) }
    }

    enum peerInfo {
        static var confirmClear: String { Localization.translate(key: "PeerInfo.Confirm.Clear", hash: 0xa31e99ee9dfc7abf) }
        static var confirmClearHistoryGroup: String { Localization.translate(key: "peerInfo.Confirm.ClearHistory.Group", hash: 0xcf247f5111ebe03c) }
        static var confirmClearHistorySavedMesssages: String { Localization.translate(key: "peerInfo.Confirm.ClearHistory.SavedMesssages", hash: 0x4e206efe3df29b14) }
        static var confirmClearHistoryUser: String { Localization.translate(key: "peerInfo.Confirm.ClearHistory.User", hash: 0x34f847f9b43daebc) }
        static var confirmClearHistoryUserBothSides: String { Localization.translate(key: "peerInfo.Confirm.ClearHistory.UserBothSides", hash: 0x222172004fd645f5) }
    }

    enum voiceOver {
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
    }
}
