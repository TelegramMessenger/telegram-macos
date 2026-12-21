import Foundation
import Localization

enum L {
    enum admins {
        static var addAdmin: String { Localization.translate(key: "Admins.AddAdmin", hash: 0x8b5d61d1b8053023) }
    }

    enum alert {
        static var cancel: String { Localization.translate(key: "Alert.Cancel", hash: 0x3ba0fae77bb80253) }
    }

    enum channel {
        static var eventLogOriginalMessage: String { Localization.translate(key: "Channel.EventLog.OriginalMessage", hash: 0xe6dd59525e63a7cd) }
    }

    enum chat {
        static var sendMessageErrorFlood: String { Localization.translate(key: "Chat.SendMessageErrorFlood", hash: 0x559dcd13a4f4d47d) }
        static var sendMessageSlowmodeError: String { Localization.translate(key: "Chat.SendMessageSlowmodeError", hash: 0xde2663fde5373615) }
    }

    enum chatList {
        static var filterAddDone: String { Localization.translate(key: "ChatList.Filter.Add.Done", hash: 0x9c422b0e9ca9e767) }
        static var filterAllChats: String { Localization.translate(key: "ChatList.Filter.AllChats", hash: 0x277433d809c3cc97) }
        static var filterConfirmRemoveHeader: String { Localization.translate(key: "ChatList.Filter.Confirm.Remove.Header", hash: 0xfb833e698058c013) }
        static var filterConfirmRemoveOK: String { Localization.translate(key: "ChatList.Filter.Confirm.Remove.OK", hash: 0x7ffecbcc320bcf06) }
        static var filterConfirmRemoveText: String { Localization.translate(key: "ChatList.Filter.Confirm.Remove.Text", hash: 0x55760f8e6e7bdf21) }
        static func filterExcludeLimitReachedNew(_ p1: Int) -> String { Localization.translate(key: "ChatList.Filter.Exclude.LimitReached.New", hash: 0x95297bcfa8735a05, [p1]) }
        static var filterIncludeLimitReached: String { Localization.translate(key: "ChatList.Filter.Include.LimitReached", hash: 0xc22d787aa6d3222d) }
        static func filterIncludeLimitReachedNew(_ p1: Int) -> String { Localization.translate(key: "ChatList.Filter.Include.LimitReached.New", hash: 0x4c91138b2f4f077a, [p1]) }
        static var filterNewTitle: String { Localization.translate(key: "ChatList.Filter.NewTitle", hash: 0x9d93325b48ef17b3) }
        static var filterTitle: String { Localization.translate(key: "ChatList.Filter.Title", hash: 0x89c8ac77366f94db) }
    }

    enum coldStart {
        static var passlockControllerEraseConfirmation: String { Localization.translate(key: "ColdStart.PasslockController.EraseConfirmation", hash: 0x679c2b080783bb91) }
        static var passlockControllerEraseFailed: String { Localization.translate(key: "ColdStart.PasslockController.EraseFailed", hash: 0xa54363c3d294a09c) }
        static var passlockControllerLogOutAndErase: String { Localization.translate(key: "ColdStart.PasslockController.LogOutAndErase", hash: 0xe04834982464a42c) }
        static var recoveryResetConfirmation: String { Localization.translate(key: "ColdStart.Recovery.ResetConfirmation", hash: 0x381b1363e0f3e530) }
        static var recoveryResetNoPasscode: String { Localization.translate(key: "ColdStart.Recovery.ResetNoPasscode", hash: 0xc101cc39dbc64e06) }
    }

    enum crashRecovery {
        static var continueAnyway: String { Localization.translate(key: "CrashRecovery.ContinueAnyway", hash: 0x65b875f80b40f182) }
        static var resetConfirm: String { Localization.translate(key: "CrashRecovery.ResetConfirm", hash: 0x59fefcab803ded99) }
        static var resetInfo: String { Localization.translate(key: "CrashRecovery.ResetInfo", hash: 0xdd3f0be722dcdf7b) }
        static var resetTitle: String { Localization.translate(key: "CrashRecovery.ResetTitle", hash: 0x2b1f984a18fef9c0) }
        static var title: String { Localization.translate(key: "CrashRecovery.Title", hash: 0xf1b27ce07109649b) }
    }

    enum eventLog {
        static func serviceShowMore(_ p1: Int) -> String { Localization.translate(key: "EventLog.Service.ShowMore_other", pluralHashes: .init(zeroHolder: 0x908fe68dd30b4262, zero: 0xdf85e88bd22f5a31, one: 0xc389d2a675741a0a, two: 0x3eed4461a9f5bf2b, few: 0xfe3c7c6008876120, many: 0x61b59cad9351de28, other: 0x245df14f34d97c23), [p1]) }
    }

    enum giveaway {
        static var channelsAddSelectChannel: String { Localization.translate(key: "Giveaway.Channels.Add.SelectChannel", hash: 0x3867b70dfc31bed0) }
        static var starChooseRandomly: String { Localization.translate(key: "Giveaway.Star.ChooseRandomly", hash: 0x2255df47c892802d) }
        static var typeSpecificModalSelectUsers: String { Localization.translate(key: "Giveaway.Type.Specific.Modal.SelectUsers", hash: 0x409e316f2c3bab0a) }
    }

    enum inApp {
        static var linksOpenLink: String { Localization.translate(key: "InApp.Links.OpenLink", hash: 0x78e2a747e716508c) }
        static var linksOpenLinkTitle: String { Localization.translate(key: "InApp.Links.OpenLinkTitle", hash: 0xeb10e8cc5797b9c2) }
    }

    enum lockdown {
        static var blockedLinks: String { Localization.translate(key: "Lockdown.Blocked.Links", hash: 0xeb51c22cd5b85241) }
    }

    enum notification {
        static func contactReacted(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.Contact.Reacted", hash: 0xef8f49a6e50481b3, [p1, p2]) }
        static func groupReacted(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Notification.Group.Reacted", hash: 0x085eb2ffdb02176a, [p1, p2, p3]) }
        static var lockedPreview: String { Localization.translate(key: "Notification.LockedPreview", hash: 0xc26ee4289cb97b3b) }
        static var markAsRead: String { Localization.translate(key: "Notification.MarkAsRead", hash: 0xa58fbbd116e0ccb9) }
        static var reactionHidden: String { Localization.translate(key: "Notification.Reaction.Hidden", hash: 0x975dcf72da0821c4) }
        static var reminder: String { Localization.translate(key: "Notification.Reminder", hash: 0xf2cea445bd12a53b) }
        static var storyHidden: String { Localization.translate(key: "Notification.Story.Hidden", hash: 0x274be98f5517acbc) }
        static var storyPosted: String { Localization.translate(key: "Notification.Story.Posted", hash: 0xe653f5e8a150e1ef) }
    }

    enum passcode {
        static var lockControllerEraseConfirmation: String { Localization.translate(key: "Passcode.LockController.EraseConfirmation", hash: 0xa12136e016ea7d29) }
        static var lockControllerEraseFailed: String { Localization.translate(key: "Passcode.LockController.EraseFailed", hash: 0xe083bd6b2b4054d0) }
        static var lockControllerLogOutAndErase: String { Localization.translate(key: "Passcode.LockController.LogOutAndErase", hash: 0x7e3c56813c722428) }
        static var unlockTouchIdReason: String { Localization.translate(key: "Passcode.UnlockTouchIdReason", hash: 0x521cfa58cb0b82d9) }
    }

    enum poll {
        static var forwardError: String { Localization.translate(key: "Poll.Forward.Error", hash: 0x56608d36f9da2868) }
    }

    enum scheduleController {
        static var title: String { Localization.translate(key: "ScheduleController.Title", hash: 0x029ff6afe652c7a7) }
    }

    enum share {
        static var incompleteDelivery: String { Localization.translate(key: "Share.IncompleteDelivery", hash: 0x5b39619ce847eb10) }
    }

    enum shareAITargets {
        static var aiAgents: String { Localization.translate(key: "ShareAITargets.AIAgents", hash: 0x794d13d84526dfd7) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonLocation: String { Localization.translate(key: "VoiceOver.Common.Location", hash: 0xac6aef8d5fba7039) }
        static var commonVolume: String { Localization.translate(key: "VoiceOver.Common.Volume", hash: 0x36955108677e1f2b) }
    }
}
