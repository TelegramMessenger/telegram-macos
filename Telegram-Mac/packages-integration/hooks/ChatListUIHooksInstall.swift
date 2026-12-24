import PlatformServices
import InputView
import CoreGraphics
import SwiftSignalKit
import ChatListUI
import FeatureScreensUI
import ApiCredentials
import ChatUI
import GalleryUI
import PreviewSenderUI
import TelegramContext
import InputDataUI

extension PeerInfoSession: @retroactive ChatListPeerInfoController {}

extension ChatController: @retroactive ChatListChatController {}

private let crashReportStore = CrashReportStore(handledKey: "crashReports.handledUntil." + ApiEnvironment.prefix)

private let harnessBundleIdentifier = "org.telegram.agent-harness"
private let harnessCrashReportStore = CrashReportStore(handledKey: "crashReports.teleharness.handledUntil." + ApiEnvironment.prefix, processName: "Dictator", formerNames: ["Teleharness"], bundleIdentifier: harnessBundleIdentifier)

private var crashReportSource: String {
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

private func crashReportIcon(bundleIdentifier: String? = nil) -> CGImage? {
    let workspace = Platform.current.workspace
    let size = CGSize(width: 60, height: 60)
    if let application = bundleIdentifier.flatMap(workspace.urlForApplication(withBundleIdentifier:)) {
        return workspace.iconImage(forFile: application.path, pixelSize: size)?.cgImage
    }
    return Platform.current.application.icon?.bitmap(pixelSize: size)?.cgImage
}

private func sendCrashReports(_ reports: [CrashReport], caption: String, context: AccountContext) {
    _ = (namedPeer(crashReportsBotUsername, context: context) |> take(1) |> deliverOnMainQueue).start(next: { peer in
        guard let peer else {
            LoomAppUI.toast(L.crashReport.couldNotOpenBot(crashReportsBotUsername), for: context.window)
            return
        }
        navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(peer.id), callback: { controller in
            LoomScreens.present("media.preview_sender", context: context, state: ["asMedia": false],
                native: ["urls": reports.map { $0.url }, "interaction": controller.chatInteraction, "caption": Updated_ChatTextInputState(string: caption)])
        })
    })
}

func makeChatListCrashReportCard(_ context: any AccountContextProtocol) -> Signal<ChatListCrashReportCard?, NoError> {
    return combineLatest(crashReportStore.reports, harnessCrashReportStore.reports) |> deliverOnMainQueue |> map { reports, harnessReports -> ChatListCrashReportCard? in
        let harness = reports.isEmpty
        let pending = harness ? harnessReports : reports
        guard let newest = pending.first else { return nil }
        let store = harness ? harnessCrashReportStore : crashReportStore
        let title = harness ? L.chatListUI.hooksInstallDictatorQuitUnexpectedly(pending.count)
            : pending.count == 1 ? L.crashReport.cardTitle : L.crashReport.cardTitleTimes(pending.count)
        let caption = harness ? L.chatListUI.hooksInstallDictatorCrashReport(newest.appVersion, newest.buildVersion)
            : L.crashReport.caption(newest.appVersion, newest.buildVersion, crashReportSource)
        let dismiss = { store.markHandled(pending) }
        return ChatListCrashReportCard(id: newest.incidentId, title: title, info: L.crashReport.cardInfo, icon: crashReportIcon(bundleIdentifier: harness ? harnessBundleIdentifier : nil), action: {
            dismiss()
            sendCrashReports(pending, caption: caption, context: context.concrete)
        }, dismiss: dismiss)
    }
}

func installChatListUIHooks() {
    var hooks = ChatListUIHooks(appPasslock: { (Platform.current.application.delegate as? AppDelegate)?.passlock },
        externalContext: { appDelegate?.supportAccountContextValue?.getExternalContext(peerId: $0, accountId: $1) })
    hooks.showRecentDownloadedGallery = { context, message, interaction in
        showChatGallery(context: context, message: message, interaction, nil, type: .recentDownloaded, chatMode: nil, chatLocation: nil)
    }
    hooks.showQuickLookPreview = { QuickLookPreview.current.show(context: $0, with: $1, stableId: $2, $3) }
    ChatListUIHooks.install(hooks)
    AppActions.register(.forumMakeGeneralIconFile) { _, color in return ForumUI.makeGeneralIconFile(color: color) }
}
