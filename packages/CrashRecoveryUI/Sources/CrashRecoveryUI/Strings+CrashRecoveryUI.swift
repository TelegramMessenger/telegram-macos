import Foundation
import Localization

enum L {
    enum crashRecovery {
        static var appStore: String { Localization.translate(key: "CrashRecovery.AppStore", hash: 0x652fca6d7574dde2) }
        static var appStoreDetail: String { Localization.translate(key: "CrashRecovery.AppStoreDetail", hash: 0xebcebcefc5e1f870) }
        static var cancel: String { Localization.translate(key: "CrashRecovery.Cancel", hash: 0xe97489e8c768bcdd) }
        static var checkAgain: String { Localization.translate(key: "CrashRecovery.CheckAgain", hash: 0x37a75a3e1597f545) }
        static var checking: String { Localization.translate(key: "CrashRecovery.Checking", hash: 0x4e913e8dce7bd52a) }
        static var checkingDetail: String { Localization.translate(key: "CrashRecovery.CheckingDetail", hash: 0xcab12cb4c56089b7) }
        static var continueAnyway: String { Localization.translate(key: "CrashRecovery.ContinueAnyway", hash: 0x65b875f80b40f182) }
        static var description: String { Localization.translate(key: "CrashRecovery.Description", hash: 0xbf883ba03efc6036) }
        static func downloadProgress(_ p1: String, _ p2: String) -> String { Localization.translate(key: "CrashRecovery.DownloadProgress", hash: 0x0a58b33f02222ecc, [p1, p2]) }
        static var downloadStarting: String { Localization.translate(key: "CrashRecovery.DownloadStarting", hash: 0x983027910ec48cc0) }
        static var downloadingButton: String { Localization.translate(key: "CrashRecovery.DownloadingButton", hash: 0x1d0e655777831042) }
        static var downloadingUpdate: String { Localization.translate(key: "CrashRecovery.DownloadingUpdate", hash: 0x29d1720addb16fef) }
        static func downloadingVersion(_ p1: String) -> String { Localization.translate(key: "CrashRecovery.DownloadingVersion", hash: 0x4a39038fe6b90263, [p1]) }
        static var failed: String { Localization.translate(key: "CrashRecovery.Failed", hash: 0xbc96013246079ec4) }
        static var failedDetail: String { Localization.translate(key: "CrashRecovery.FailedDetail", hash: 0x9ddc48b9e217ec6b) }
        static var install: String { Localization.translate(key: "CrashRecovery.Install", hash: 0x9defaef16d66d5f6) }
        static var installing: String { Localization.translate(key: "CrashRecovery.Installing", hash: 0x108127eae97ca3a6) }
        static var installingButton: String { Localization.translate(key: "CrashRecovery.InstallingButton", hash: 0x6126e1d86c580523) }
        static var installingDetail: String { Localization.translate(key: "CrashRecovery.InstallingDetail", hash: 0x1a6b709d5685abb6) }
        static var openAppStore: String { Localization.translate(key: "CrashRecovery.OpenAppStore", hash: 0x406d4913626b5c97) }
        static var openWebsite: String { Localization.translate(key: "CrashRecovery.OpenWebsite", hash: 0xb8440076d99c1ad0) }
        static var preparingButton: String { Localization.translate(key: "CrashRecovery.PreparingButton", hash: 0x9fbb4c771ba2af51) }
        static var preparingDetail: String { Localization.translate(key: "CrashRecovery.PreparingDetail", hash: 0xa6a311cc571805db) }
        static var preparingUpdate: String { Localization.translate(key: "CrashRecovery.PreparingUpdate", hash: 0x9393151a3effb2d6) }
        static func preparingVersion(_ p1: String) -> String { Localization.translate(key: "CrashRecovery.PreparingVersion", hash: 0xd71cbb4fe7dee2dc, [p1]) }
        static var quit: String { Localization.translate(key: "CrashRecovery.Quit", hash: 0x12436d054e01bf0f) }
        static var readyDetail: String { Localization.translate(key: "CrashRecovery.ReadyDetail", hash: 0x23b828a31ebfe6f9) }
        static var readyUpdate: String { Localization.translate(key: "CrashRecovery.ReadyUpdate", hash: 0xb43398633e92ec34) }
        static func readyVersion(_ p1: String) -> String { Localization.translate(key: "CrashRecovery.ReadyVersion", hash: 0xc815315df59e752c, [p1]) }
        static var reset: String { Localization.translate(key: "CrashRecovery.Reset", hash: 0x1c63c55d5e9cda79) }
        static var resetConfirm: String { Localization.translate(key: "CrashRecovery.ResetConfirm", hash: 0x59fefcab803ded99) }
        static var resetInfo: String { Localization.translate(key: "CrashRecovery.ResetInfo", hash: 0xdd3f0be722dcdf7b) }
        static var resetTitle: String { Localization.translate(key: "CrashRecovery.ResetTitle", hash: 0x2b1f984a18fef9c0) }
        static var title: String { Localization.translate(key: "CrashRecovery.Title", hash: 0xf1b27ce07109649b) }
        static var tryAgain: String { Localization.translate(key: "CrashRecovery.TryAgain", hash: 0xe432997eefe0e0e0) }
        static var upToDate: String { Localization.translate(key: "CrashRecovery.UpToDate", hash: 0x699b54200b09dd0e) }
        static var upToDateDetail: String { Localization.translate(key: "CrashRecovery.UpToDateDetail", hash: 0x23a62b526ad7a9c6) }
        static var update: String { Localization.translate(key: "CrashRecovery.Update", hash: 0xfd77429877db8177) }
        static var website: String { Localization.translate(key: "CrashRecovery.Website", hash: 0xc216b268a94f3812) }
        static var websiteDetail: String { Localization.translate(key: "CrashRecovery.WebsiteDetail", hash: 0xe4ad53caf11eeb25) }
        static var websiteLink: String { Localization.translate(key: "CrashRecovery.WebsiteLink", hash: 0x89f47e9fbdafa8df) }
    }

    enum inApp {
        static var linksOpenLink: String { Localization.translate(key: "InApp.Links.OpenLink", hash: 0x78e2a747e716508c) }
        static var linksOpenLinkTitle: String { Localization.translate(key: "InApp.Links.OpenLinkTitle", hash: 0xeb10e8cc5797b9c2) }
    }

    enum lockdown {
        static var blockedLinks: String { Localization.translate(key: "Lockdown.Blocked.Links", hash: 0xeb51c22cd5b85241) }
    }
}
