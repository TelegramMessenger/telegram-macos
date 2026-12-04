import Foundation
import Localization

enum L {
    enum alert {
        static var cancel: String { Localization.translate(key: "Alert.Cancel", hash: 0x3ba0fae77bb80253) }
        static var ok: String { Localization.translate(key: "Alert.OK", hash: 0xf1b518821c25c9c1) }
    }

    enum locationPreview {
        static var title: String { Localization.translate(key: "LocationPreview.Title", hash: 0x1fdbbeaa1b7b3a46) }
    }

    enum modal {
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
        static var save: String { Localization.translate(key: "Modal.Save", hash: 0xa32c29c95383babb) }
    }

    enum peer {
        static var statusOnline: String { Localization.translate(key: "Peer.Status.online", hash: 0x4c12952407fac4c9) }
    }

    enum recentSessions {
        static var confirmRevoke: String { Localization.translate(key: "RecentSessions.Confirm.Revoke", hash: 0x6e102a50f988f5f9) }
        static var confirmTerminateOthers: String { Localization.translate(key: "RecentSessions.Confirm.TerminateOthers", hash: 0xced748b0d394fdf9) }
        static var controllerRename: String { Localization.translate(key: "RecentSessions.Controller.Rename", hash: 0xfc45b6b73ebf6d8e) }
        static var errorFreshReset: String { Localization.translate(key: "RecentSessions.Error.FreshReset", hash: 0x14e13baab8212a7d) }
        static var incompleteAttemptDesc: String { Localization.translate(key: "RecentSessions.IncompleteAttemptDesc", hash: 0x4e6c4037d2693304) }
        static var incompleteAttemptHeader: String { Localization.translate(key: "RecentSessions.IncompleteAttemptHeader", hash: 0xe5cdfd2ac923007e) }
        static var ttlHeader: String { Localization.translate(key: "RecentSessions.TTL.Header", hash: 0x5bb685365418ffe3) }
        static var ttlText: String { Localization.translate(key: "RecentSessions.TTL.Text", hash: 0xd86fc01338f5c98c) }
    }

    enum renameDevice {
        static var controllerDeviceNameHeader: String { Localization.translate(key: "RenameDevice.Controller.DeviceNameHeader", hash: 0xa6758d2f0ef41e5b) }
        static var controllerDeviceNameInfo: String { Localization.translate(key: "RenameDevice.Controller.DeviceNameInfo", hash: 0x9926f3f928e7418f) }
        static var controllerTitle: String { Localization.translate(key: "RenameDevice.Controller.Title", hash: 0xfb04084df49ebeba) }
    }

    enum sessionModal {
        static var controllerConnectionHeader: String { Localization.translate(key: "SessionModal.Controller.ConnectionHeader", hash: 0x30764444667c6e49) }
        static var controllerDeviceHeader: String { Localization.translate(key: "SessionModal.Controller.DeviceHeader", hash: 0xdda2137223d18ada) }
        static var controllerFirstSignedAt: String { Localization.translate(key: "SessionModal.Controller.FirstSignedAt", hash: 0x5802d36f2728810c) }
        static var controllerLastActive: String { Localization.translate(key: "SessionModal.Controller.LastActive", hash: 0xb838307b11f73a79) }
        static var controllerLocationNotFound: String { Localization.translate(key: "SessionModal.Controller.LocationNotFound", hash: 0x224c71b823681d70) }
        static var controllerOS: String { Localization.translate(key: "SessionModal.Controller.OS", hash: 0x97ca7db605bea51a) }
        static var controllerOfficialApp: String { Localization.translate(key: "SessionModal.Controller.OfficialApp", hash: 0xbaef516a3e9d1665) }
        static var controllerVersion: String { Localization.translate(key: "SessionModal.Controller.Version", hash: 0xe72d5a2f48f655af) }
    }

    enum sessionPreview {
        static var acceptCalls: String { Localization.translate(key: "SessionPreview.Accept.Calls", hash: 0xa349ef3c611f2af0) }
        static var acceptHeader: String { Localization.translate(key: "SessionPreview.AcceptHeader", hash: 0x2d331d0508d4e8c8) }
        static var acceptSecret: String { Localization.translate(key: "SessionPreview.Accept.Secret", hash: 0x8c2bd5fa98890b9b) }
        static var app: String { Localization.translate(key: "SessionPreview.App", hash: 0x241f6552e8621ab0) }
        static var ip: String { Localization.translate(key: "SessionPreview.Ip", hash: 0xde91fcfa99c52757) }
        static var ipDesc: String { Localization.translate(key: "SessionPreview.IpDesc", hash: 0xcacb75d03e800e5c) }
        static var location: String { Localization.translate(key: "SessionPreview.Location", hash: 0x657e3158efb6c733) }
        static var title: String { Localization.translate(key: "SessionPreview.Title", hash: 0xfe607390365f4aee) }
    }

    enum sessions {
        static var activeSessionsHeader: String { Localization.translate(key: "Sessions.ActiveSessionsHeader", hash: 0xd0d14e7554c14d73) }
        static var currentSessionHeader: String { Localization.translate(key: "Sessions.CurrentSessionHeader", hash: 0x5028dbd9d6181a59) }
        static var terminateDescription: String { Localization.translate(key: "Sessions.TerminateDescription", hash: 0x8db76161e25ba1e3) }
        static var terminateOthers: String { Localization.translate(key: "Sessions.TerminateOthers", hash: 0x874902a85f1724b2) }
    }

    enum telegram {
        static var recentSessionsController: String { Localization.translate(key: "Telegram.RecentSessionsController", hash: 0x655cedcc68601ef4) }
        static var webSessionsController: String { Localization.translate(key: "Telegram.WebSessionsController", hash: 0x835007d4dffb9863) }
    }

    enum timer {
        static func days(_ p1: Int) -> String { Localization.translate(key: "Timer.Days_other", pluralHashes: .init(zeroHolder: 0xba543375b592a9fa, zero: 0x81ba2b6af3deb687, one: 0x677c14679222432d, two: 0x0ae4e4ff7d21c1b1, few: 0x1dc03c9b1412a19d, many: 0x414726f459958282, other: 0x5e02bc045439edb4), [p1]) }
        static func months(_ p1: Int) -> String { Localization.translate(key: "Timer.Months_other", pluralHashes: .init(zeroHolder: 0xfa1d18c169255f03, zero: 0x3114e033f42a7ef1, one: 0x9b8ed332bb61cb4a, two: 0xce784e9968e9d4e4, few: 0xa0ecbe12faf77519, many: 0xd9706b35fd68f3c5, other: 0xbdf5813645e4fc1e), [p1]) }
        static func seconds(_ p1: Int) -> String { Localization.translate(key: "Timer.Seconds_other", pluralHashes: .init(zeroHolder: 0x30a1c6cb95268464, zero: 0x80898bb2b612916f, one: 0x239a88219293a14d, two: 0x87f0d1d5b33365c6, few: 0x00293052586a664d, many: 0x1ebb81dfb46b6306, other: 0x5b107c9a82eb7979), [p1]) }
        static func weeks(_ p1: Int) -> String { Localization.translate(key: "Timer.Weeks_other", pluralHashes: .init(zeroHolder: 0x49245a0568a97151, zero: 0x497b5dfff7c8aa50, one: 0x1fdf7b0e78d2817b, two: 0xe157b51c829b016f, few: 0x7d0da76277328b93, many: 0x7b03888db4dcbcc5, other: 0x7be20bc51259c6bc), [p1]) }
        static func years(_ p1: Int) -> String { Localization.translate(key: "Timer.Years_other", pluralHashes: .init(zeroHolder: 0x6e7a3fc1aa83d539, zero: 0x321cf298a8cdf2d2, one: 0x7ac6aeed3111aaaf, two: 0x3d94a802ceea1597, few: 0xebb0f0d4e89d9d7e, many: 0x5ebadda502c67554, other: 0xfc0b1d8b6ded4095), [p1]) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonLoading: String { Localization.translate(key: "VoiceOver.Common.Loading", hash: 0xfe3db62f295b4297) }
    }

    enum webAuthorizations {
        static var confirmRevoke: String { Localization.translate(key: "WebAuthorizations.Confirm.Revoke", hash: 0x1a391557daecdf28) }
        static var confirmRevokeAll: String { Localization.translate(key: "WebAuthorizations.Confirm.RevokeAll", hash: 0x8dbb72339e01d556) }
        static var loggedInDescrpiption: String { Localization.translate(key: "WebAuthorizations.LoggedIn.Descrpiption", hash: 0x9dc7f4593b7733d9) }
        static var logout: String { Localization.translate(key: "WebAuthorizations.Logout", hash: 0xdfdeeec98f1b1374) }
        static var logoutAll: String { Localization.translate(key: "WebAuthorizations.LogoutAll", hash: 0xef8e291b6ea49e8f) }
        static var logoutAllDescription: String { Localization.translate(key: "WebAuthorizations.LogoutAll.Description", hash: 0xd07e520ba08eae7f) }
    }
}
