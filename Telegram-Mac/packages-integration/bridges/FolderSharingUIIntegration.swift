import Cocoa
import FolderSharingUI
import TelegramCore
import Postbox
import SwiftSignalKit
import TGUIKit
import AlertsUI
import InactiveChannelsUI
import InputDataUI
import PremiumUI
import ShareUI
import TelegramUtils

func ShareCloudFolderController(context: AccountContext, filter: ChatListFilter, link: ExportedChatFolderLink?, updated: @escaping (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void) -> ModalViewController? {
    return FolderSharingUI.ShareCloudFolderController(context: context, environment: AppFolderSharingUIEnvironment(context), filter: filter, link: link, updated: updated)
}

func SharedFolderClosureController(context: AccountContext, content: JoinCloudFolderMode) -> ModalViewController? {
    return FolderSharingUI.SharedFolderClosureController(context: context, environment: AppFolderSharingUIEnvironment(context), content: content)
}

func loadAndShowSharedFolder(context: AccountContext, slug: String) {
    FolderSharingUI.loadAndShowSharedFolder(context: context, environment: AppFolderSharingUIEnvironment(context), slug: slug)
}

func shareSharedFolder(context: AccountContext, filter: ChatListFilter) {
    FolderSharingUI.shareSharedFolder(context: context, environment: AppFolderSharingUIEnvironment(context), filter: filter)
}

func deleteSharedFolder(context: AccountContext, filter: ChatListFilter) {
    FolderSharingUI.deleteSharedFolder(context: context, environment: AppFolderSharingUIEnvironment(context), filter: filter)
}

func peerCanBeSharedInFolder(_ peer: Peer, filter: ChatListFilter? = nil) -> Bool {
    return FolderSharingUI.peerCanBeSharedInFolder(peer, filter: filter)
}

final class AppFolderSharingUIEnvironment: FolderSharingUIEnvironment {
    private let context: AccountContext

    init(_ context: AccountContext) {
        self.context = context
    }

    func sharingLimits(current: ChatListFilter, links: [ExportedChatFolderLink]?) -> Signal<(limitFilters: Bool, limitInvites: Bool), NoError> {
        return shareFolderPremiumLimits(context: context, current: current, links: links)
    }

    func navigateToFilter(_ id: Int32) {
        navigateToChatListFilter(id, context: context)
    }

    func showPremiumLimit(_ limit: FolderSharingPremiumLimit) {
        folderSharingPresentPremium(context, limit: limit)
    }

    func showInactiveChannels() {
        folderSharingPresentInactiveChannels(context)
    }

    func copyToClipboard(_ text: String) {
        folderSharingCopyToClipboard(text)
    }

    func shareLink(_ link: String) {
        if let modal = ShareModalController(ShareLinkObject(context, link: link)) {
            showModal(with: modal, for: context.window)
        }
    }

    func promptLinkName(initialText: String, callback: @escaping (String) -> Void) {
        if let controller = TextInputController(context: context, title: L.shareFolder.nameLinkTitle, placeholder: L.shareFolder.nameLinkPlaceholder, initialText: initialText, limit: 32, callback: callback) {
            showModal(with: controller, for: context.window)
        }
    }

    func alert(_ text: String) {
        folderSharingPresentAlert(context, text: text)
    }

    func showText(_ text: String, title: String?) {
        showModalText(for: context.window, text: text, title: title)
    }

    func confirm(header: String?, information: String?, ok: String?, successHandler: @escaping () -> Void) {
        verifyAlert_button(for: context.window, header: header ?? appName, information: information, ok: ok ?? L.alert.ok, successHandler: { _ in successHandler() })
    }
}

private func folderSharingPresentPremium(_ context: AccountContext, limit: FolderSharingPremiumLimit) {
    switch limit {
    case .folders: showPremiumLimit(context: context, type: .folders)
    case .sharedFolders: showPremiumLimit(context: context, type: .sharedFolders)
    case .sharedInvites: showPremiumLimit(context: context, type: .sharedInvites)
    case .channels: showPremiumLimit(context: context, type: .channels)
    }
}

private func folderSharingPresentInactiveChannels(_ context: AccountContext) {
    showInactiveChannels(context: context, source: .join)
}

private func folderSharingCopyToClipboard(_ text: String) {
    copyToClipboard(text)
}

private func folderSharingPresentAlert(_ context: AccountContext, text: String) {
    alert(for: context.window, info: text)
}
