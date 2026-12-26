import AppWiring
import PlatformServices
import SwiftSignalKit
import ChatListUI
import FeatureScreensUI
import ApiCredentials
import ChatUI
import GalleryUI
import TelegramContext
import InputDataUI

extension PeerInfoSession: @retroactive ChatListPeerInfoController {}

var crashReportSource: String {
    #if APP_STORE
    return "appstore"
    #elseif STABLE
    return "stable"
    #elseif BETA
    return "beta"
    #elseif ALPHA
    return "alpha"
    #elseif GITHUB
    return "github"
    #else
    return "debug"
    #endif
}

func crashedDictator() -> CrashedProgram {
    let bundleIdentifier = "org.telegram.agent-harness"
    let reports = CrashReportStore(handledKey: "crashReports.teleharness.handledUntil." + ApiEnvironment.prefix, processName: "Dictator", formerNames: ["Teleharness"], bundleIdentifier: bundleIdentifier)
    return CrashedProgram(reports: reports, bundleIdentifier: bundleIdentifier, title: L.chatListUI.hooksInstallDictatorQuitUnexpectedly, caption: { L.chatListUI.hooksInstallDictatorCrashReport($0.appVersion, $0.buildVersion) })
}
