import Foundation
import Localization

enum L {
    enum appUpdate {
        static var downloading: String { Localization.translate(key: "AppUpdate.Downloading", hash: 0xd799f380db6a65f3) }
    }

    enum lockdown {
        static var blockedBots: String { Localization.translate(key: "Lockdown.Blocked.Bots", hash: 0xf851775695ed014c) }
        static var blockedNonContactChats: String { Localization.translate(key: "Lockdown.Blocked.NonContactChats", hash: 0x41a95ef43604d8ea) }
        static var blockedNonContactMedia: String { Localization.translate(key: "Lockdown.Blocked.NonContactMedia", hash: 0x48294ac90b9f0fc0) }
        static var blockedRiskyFiles: String { Localization.translate(key: "Lockdown.Blocked.RiskyFiles", hash: 0x95b93012f211fcdf) }
        static func chatConfirmationNonContactInfo(_ p1: String) -> String { Localization.translate(key: "Lockdown.ChatConfirmation.NonContactInfo", hash: 0xf1e4a4eb6f98fd39, [p1]) }
        static var chatConfirmationOpenChat: String { Localization.translate(key: "Lockdown.ChatConfirmation.OpenChat", hash: 0x53f1070c5b503068) }
        static var chatConfirmationOpenNonContactChatTitle: String { Localization.translate(key: "Lockdown.ChatConfirmation.OpenNonContactChatTitle", hash: 0x664eebf21835b42c) }
        static var chatConfirmationThisPerson: String { Localization.translate(key: "Lockdown.ChatConfirmation.ThisPerson", hash: 0x0898082fa43c4570) }
        static func confirmIsBot(_ p1: String) -> String { Localization.translate(key: "Lockdown.Confirm.IsBot", hash: 0xe37d7e6d4b9b187f, [p1]) }
        static var confirmOpenBotChatTitle: String { Localization.translate(key: "Lockdown.Confirm.OpenBotChatTitle", hash: 0xdcea67ef15df3218) }
        static var confirmShowMedia: String { Localization.translate(key: "Lockdown.Confirm.ShowMedia", hash: 0xdd3fe2dfdcb535c2) }
        static var confirmShowMediaInfo: String { Localization.translate(key: "Lockdown.Confirm.ShowMediaInfo", hash: 0xf1d4d822bb261d8b) }
        static var confirmShowMediaTitle: String { Localization.translate(key: "Lockdown.Confirm.ShowMediaTitle", hash: 0x9a05304fb0ca283e) }
        static var fileActionsDownload: String { Localization.translate(key: "Lockdown.FileActions.Download", hash: 0x4e637a14bd721157) }
        static func fileActionsDownloadRiskyFileInfo(_ p1: String) -> String { Localization.translate(key: "Lockdown.FileActions.DownloadRiskyFileInfo", hash: 0x954c45277f9d4597, [p1]) }
        static var fileActionsDownloadRiskyFileTitle: String { Localization.translate(key: "Lockdown.FileActions.DownloadRiskyFileTitle", hash: 0x47a476a6aad626b8) }
        static var fileActionsExportFile: String { Localization.translate(key: "Lockdown.FileActions.ExportFile", hash: 0xd36cddc0c1bdd863) }
        static func fileActionsExportRiskyFileInfo(_ p1: String) -> String { Localization.translate(key: "Lockdown.FileActions.ExportRiskyFileInfo", hash: 0x3b5d2a9025cd65ab, [p1]) }
        static var fileActionsExportRiskyFileTitle: String { Localization.translate(key: "Lockdown.FileActions.ExportRiskyFileTitle", hash: 0x690594c83e631f95) }
    }

    enum messages {
        static var fileSavedToDownloadFolder: String { Localization.translate(key: "Messages.File.SavedToDownloadFolder", hash: 0xa7716e6a25d92165) }
        static var fileStateLocal: String { Localization.translate(key: "Messages.File.State.Local", hash: 0x2ec4353cd9b159ce) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
    }

    enum notificationSound {
        static var toneVoice: String { Localization.translate(key: "NotificationSound.Tone.Voice", hash: 0xab8e2a726d104f55) }
    }

    enum notificationsSound {
        static var alert: String { Localization.translate(key: "NotificationsSound.Alert", hash: 0x0264792507aaaeaf) }
        static var aurora: String { Localization.translate(key: "NotificationsSound.Aurora", hash: 0xd3b3304bf3459d9f) }
        static var bamboo: String { Localization.translate(key: "NotificationsSound.Bamboo", hash: 0x4c344349d93ff308) }
        static var bell: String { Localization.translate(key: "NotificationsSound.Bell", hash: 0x4f8f639bbacd6a71) }
        static var calypso: String { Localization.translate(key: "NotificationsSound.Calypso", hash: 0x8c7d79626a60a151) }
        static var chime: String { Localization.translate(key: "NotificationsSound.Chime", hash: 0x23fbdddc79bb3486) }
        static var chord: String { Localization.translate(key: "NotificationsSound.Chord", hash: 0x67de559537e02b34) }
        static var circles: String { Localization.translate(key: "NotificationsSound.Circles", hash: 0x9286ac0b222b4d58) }
        static var complete: String { Localization.translate(key: "NotificationsSound.Complete", hash: 0xfd7ceb74b9f1dead) }
        static var glass: String { Localization.translate(key: "NotificationsSound.Glass", hash: 0x3e6d29c481d10406) }
        static var hello: String { Localization.translate(key: "NotificationsSound.Hello", hash: 0xb615acfcfb7baf1d) }
        static var input: String { Localization.translate(key: "NotificationsSound.Input", hash: 0xdc2572d0621bce61) }
        static var keys: String { Localization.translate(key: "NotificationsSound.Keys", hash: 0x182fa31922366eda) }
        static var none: String { Localization.translate(key: "NotificationsSound.None", hash: 0x5187248eb4ff4962) }
        static var note: String { Localization.translate(key: "NotificationsSound.Note", hash: 0xe5ddb19bf4908d3e) }
        static var popcorn: String { Localization.translate(key: "NotificationsSound.Popcorn", hash: 0xf03483dde3f2dbc9) }
        static var pulse: String { Localization.translate(key: "NotificationsSound.Pulse", hash: 0x9be7839ec925caf0) }
        static var synth: String { Localization.translate(key: "NotificationsSound.Synth", hash: 0x70cf06e7fafdd314) }
        static var telegraph: String { Localization.translate(key: "NotificationsSound.Telegraph", hash: 0xec69a096e9e941f1) }
        static var tremolo: String { Localization.translate(key: "NotificationsSound.Tremolo", hash: 0x06e0f8c5f5973a89) }
        static var tritone: String { Localization.translate(key: "NotificationsSound.Tritone", hash: 0x15c57128d2964f85) }
    }

    enum peerInfo {
        static var notificationsDefault: String { Localization.translate(key: "PeerInfo.NotificationsDefault", hash: 0xb51ca7470a9f89e6) }
        static func notificationsDefaultSound(_ p1: String) -> String { Localization.translate(key: "PeerInfo.NotificationsDefaultSound", hash: 0x1d8d27b049f62efa, [p1]) }
    }

    enum quickLook {
        static var preview: String { Localization.translate(key: "QuickLook.Preview", hash: 0x0c996ba415d06607) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }
}
