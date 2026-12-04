import Foundation
import Localization

enum L {
    enum coldStart {
        static var passlockControllerTryAgain: String { Localization.translate(key: "ColdStart.PasslockController.TryAgain", hash: 0x14425d001ab381e4) }
        static var recoveryNotReady: String { Localization.translate(key: "ColdStart.Recovery.NotReady", hash: 0xd73df110d32faaca) }
        static var recoveryOpening: String { Localization.translate(key: "ColdStart.Recovery.Opening", hash: 0x4ddd1ebe6e08d6f7) }
        static var shareExtensionDataUnavailable: String { Localization.translate(key: "ColdStart.ShareExtension.DataUnavailable", hash: 0x952a02f98ace31d5) }
        static var shareExtensionDiskUnavailable: String { Localization.translate(key: "ColdStart.ShareExtension.DiskUnavailable", hash: 0xd72fef0780898155) }
    }

    enum deviceKeyRecovery {
        static var automaticContinuation: String { Localization.translate(key: "DeviceKeyRecovery.AutomaticContinuation", hash: 0xf6fffaf767660f2b) }
        static var waiting: String { Localization.translate(key: "DeviceKeyRecovery.Waiting", hash: 0x8dab6e634c6e6125) }
    }

    enum input {
        static var quoteCollapsed: String { Localization.translate(key: "Input.Quote.Collapsed", hash: 0x151552785cc0ecf7) }
        static var quoteExpanded: String { Localization.translate(key: "Input.Quote.Expanded", hash: 0x93080e173bf90266) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
        static var savedMessages: String { Localization.translate(key: "Peer.SavedMessages", hash: 0xeb9eb149f3bc1707) }
    }

    enum previewSender {
        static var commentPlaceholder: String { Localization.translate(key: "PreviewSender.CommentPlaceholder", hash: 0xfbc00381762d241d) }
    }

    enum search {
        static var separatorRecent: String { Localization.translate(key: "Search.Separator.Recent", hash: 0x838383040b871d23) }
    }

    enum searchField {
        static var search: String { Localization.translate(key: "SearchField.Search", hash: 0x558e93b602a1505a) }
    }

    enum shareExtension {
        static var passcodePlaceholder: String { Localization.translate(key: "ShareExtension.Passcode.Placeholder", hash: 0xbce663e65d3f7eea) }
        static func uploading(_ p1: String) -> String { Localization.translate(key: "ShareExtension.Uploading", hash: 0x1eea83c61378991c, [p1]) }
    }

    enum statusBar {
        static var activate: String { Localization.translate(key: "StatusBar.Activate", hash: 0x5b4099d2c34aecfd) }
        static var hide: String { Localization.translate(key: "StatusBar.Hide", hash: 0x50bf7ff1b91ab585) }
        static var quit: String { Localization.translate(key: "StatusBar.Quit", hash: 0x7e10ac13536db748) }
    }

    enum unscoped {
        static var bullet: String { Localization.translate(key: "bullet", hash: 0xc20177218d1f4d87) }
    }

    enum voiceOver {
        static var commonBack: String { Localization.translate(key: "VoiceOver.Common.Back", hash: 0x7a0a692aacf27b5f) }
        static var commonCancel: String { Localization.translate(key: "VoiceOver.Common.Cancel", hash: 0x80d05453abbc7f4d) }
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonProfilePhoto: String { Localization.translate(key: "VoiceOver.Common.ProfilePhoto", hash: 0x6b5c1731ea40ab68) }
        static var commonSelected: String { Localization.translate(key: "VoiceOver.Common.Selected", hash: 0x593525eccec2ef52) }
        static var commonUnlock: String { Localization.translate(key: "VoiceOver.Common.Unlock", hash: 0x5b9493ac906414ff) }
        static var messageContextSend: String { Localization.translate(key: "VoiceOver.MessageContextSend", hash: 0xdce2ee904c787857) }
    }
}
