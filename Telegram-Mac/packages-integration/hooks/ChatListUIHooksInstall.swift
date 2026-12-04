import TelegramMediaUtils
import Cocoa
import Localization
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatListUI
import ForumSettingsUI
import SidebarUI
import CrashReports
import ApiCredentials
import ChatUI
import GalleryUI
import PreviewSenderUI
import TelegramContext

extension FWDNavigationAction: @retroactive ChatListForwardAction {

}

extension PeerInfoController: @retroactive ChatListPeerInfoController {

}

extension ChatController: @retroactive ChatListChatController {

}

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
    var rect = NSMakeRect(0, 0, 60, 60)
    let image = bundleIdentifier.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSApp.applicationIconImage
    return image?.cgImage(forProposedRect: &rect, context: nil, hints: nil)
}

private func sendCrashReports(_ reports: [CrashReport], caption: String, context: AccountContext) {
    _ = (context.engine.peers.resolvePeerByName(name: crashReportsBotUsername, referrer: nil) |> filter { $0 != .progress } |> take(1) |> deliverOnMainQueue).start(next: { result in
        guard let peer = result.result else {
            showModalText(for: context.window, text: L.crashReport.couldNotOpenBot(crashReportsBotUsername))
            return
        }
        navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(peer.id), callback: { controller in
            if let preview = PreviewSenderController(urls: reports.map { $0.url }, chatInteraction: controller.chatInteraction, asMedia: false, attributedString: NSAttributedString(string: caption)) {
                showModal(with: preview, for: context.window)
            }
        })
    })
}

func mapChatListInAppLink(_ link: inAppLink) -> ChatListInAppLink {
    switch link {
    case let .followResolvedName(link, username, postId, forceProfile, context, action, callback):
        return .followResolvedName(link: link, username: username, postId: postId, forceProfile: forceProfile, context: context, action: action, callback: callback)
    default:
        return .other
    }
}

func makeChatListCrashReportCard(_ context: any AccountContextProtocol) -> Signal<ChatListCrashReportCard?, NoError> {
    return combineLatest(crashReportStore.reports, harnessCrashReportStore.reports) |> deliverOnMainQueue |> map { reports, harnessReports -> ChatListCrashReportCard? in
        if let newest = reports.first {
            let title = reports.count == 1 ? L.crashReport.cardTitle : L.crashReport.cardTitleTimes(reports.count)
            let caption = L.crashReport.caption(newest.appVersion, newest.buildVersion, crashReportSource)
            return ChatListCrashReportCard(id: newest.incidentId, title: title, info: L.crashReport.cardInfo, icon: crashReportIcon(), action: {
                crashReportStore.markHandled(reports)
                sendCrashReports(reports, caption: caption, context: context.concrete)
            }, dismiss: {
                crashReportStore.markHandled(reports)
            })
        }
        guard let newest = harnessReports.first else {
            return nil
        }
        let title = L.chatListUI.hooksInstallDictatorQuitUnexpectedly(harnessReports.count)
        let caption = L.chatListUI.hooksInstallDictatorCrashReport(newest.appVersion, newest.buildVersion)
        return ChatListCrashReportCard(id: newest.incidentId, title: title, info: L.crashReport.cardInfo, icon: crashReportIcon(bundleIdentifier: harnessBundleIdentifier), action: {
            harnessCrashReportStore.markHandled(harnessReports)
            sendCrashReports(harnessReports, caption: caption, context: context.concrete)
        }, dismiss: {
            harnessCrashReportStore.markHandled(harnessReports)
        })
    }
}

func installChatListUIHooks() {
    var hooks = ChatListUIHooks(appPasslock: {
        return (NSApp.delegate as? AppDelegate)?.passlock
    }, externalContext: { peerId, accountId in
        return appDelegate?.supportAccountContextValue?.getExternalContext(peerId: peerId, accountId: accountId)
    }, chatListFilterId: { filter in
        return filter.id
    })
    hooks.showRecentDownloadedGallery = { context, message, interaction in
        showChatGallery(context: context, message: message, interaction, nil, type: .recentDownloaded, chatMode: nil, chatLocation: nil)
    }
    hooks.showQuickLookPreview = { context, media, stableId, interaction in
        QuickLookPreview.current.show(context: context, with: media, stableId: stableId, interaction)
    }
    ChatListUIHooks.install(hooks)
    AppActions.register(.forumRandomTopicColor) { _, _ in
        return ForumUI.randomTopicColor()
    }
    AppActions.register(.forumMakeIconFile) { _, input in
        return ForumUI.makeIconFile(title: input.0, iconColor: input.1, isGeneral: input.2)
    }
    AppActions.register(.forumOpenTopic) { context, input in
        return ForumUI.openTopic(input.0, peerId: input.1, context: context)
    }
}
