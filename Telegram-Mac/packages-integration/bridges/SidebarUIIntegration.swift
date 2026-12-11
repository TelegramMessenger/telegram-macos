import Cocoa
import SidebarUI
import ChatListUI
import TelegramCore
import Postbox
import SwiftSignalKit
import TGUIKit
import InAppSettings
import InputDataUI
import AlertsUI
import ChatListUI
import ChatModeTypes
import InactiveChannelsUI
import InlineStickerLayer
import LocalAnimations
import PremiumUI
import SelectColorUI
import ShareUI
import TelegramContext
import TelegramUtils
import LoomUI

extension ChatListFolderDropTarget: SidebarFolderDropTarget {
}

func navigateToChatListFilter(_ filter: Int32, context: AccountContext) {

    context.bindings.mainViewController.chatList.updateFilter { state in
        return state.withUpdatedFilterId(filter)
    }

    let rootNavigation = context.bindings.rootNavigation()

    let leftController = context.bindings.mainViewController
    leftController.showChatList()

    leftController.navigation.close(animated: true)

    if context.layout == .single {
        rootNavigation.close(animated: true)
    }
}

func ChatListFiltersListController(context: AccountContext) -> ViewController {
    return SidebarUI.ChatListFiltersListController(context: context, environment: AppSidebarUIEnvironment(context))
}

func ChatListFilterController(context: AccountContext, filter: ChatListFilter, isNew: Bool = false) -> ViewController? {
    return SidebarUI.ChatListFilterController(context: context, environment: AppSidebarUIEnvironment(context), filter: filter, isNew: isNew)
}

func filterContextMenuItems(_ filter: ChatListFilter, unreadCount: Int?, includeAllMuted: Bool? = nil, context: AccountContext) -> [ContextMenuItem] {
    return SidebarUI.filterContextMenuItems(filter, unreadCount: unreadCount, includeAllMuted: includeAllMuted, context: context, environment: AppSidebarUIEnvironment(context))
}

func shareFolderPremiumLimits(context: AccountContext, current: ChatListFilter, links: [ExportedChatFolderLink]?) -> Signal<(limitFilters: Bool, limitInvites: Bool), NoError> {
    return SidebarUI.shareFolderPremiumLimits(context: context, environment: AppSidebarUIEnvironment(context), current: current, links: links)
}

extension LeftSidebarController {
    convenience init(_ context: AccountContext, filterData: Signal<FilterData, NoError>, updateFilter: @escaping (_ f: (FilterData) -> FilterData) -> Void) {
        self.init(context, environment: AppSidebarUIEnvironment(context), filterData: filterData |> distinctUntilChanged(isEqual: { lhs, rhs in lhs.tabs == rhs.tabs && lhs.filter.id == rhs.filter.id }) |> map { SidebarState(tabs: $0.tabs, selectedFilterId: $0.filter.id) }, badges: chatListFilterItems(engine: context.engine, accountManager: context.sharedContext.accountManager))
    }
}

private func sidebarAlert(_ context: AccountContext, text: String) {
    alert(for: context.window, info: text)
}

private func sidebarDeleteSharedFolder(_ context: AccountContext, filter: ChatListFilter) {
    deleteSharedFolder(context: context, filter: filter)
}

private func sidebarPeerCanBeShared(_ peer: Peer) -> Bool {
    return peerCanBeSharedInFolder(peer)
}

private func sidebarPremiumLimit(_ context: AccountContext, limit: SidebarPremiumLimit) {
    switch limit {
    case .folders:
        LoomScreens.open("premium.limit", context: context, native: ["type": PremiumLimitController.LimitType.folders], presentation: .modal)
    case .sharedFolders: showPremiumLimit(context: context, type: .sharedFolders)
    case .sharedInvites: showPremiumLimit(context: context, type: .sharedInvites)
    case .channels: showPremiumLimit(context: context, type: .channels)
    }
}

private func sidebarInactiveChannels(_ context: AccountContext) {
    showInactiveChannels(context: context, source: .join)
}

final class AppSidebarUIEnvironment: SidebarUIEnvironment {
    private let accountContext: AccountContext
    var context: any AccountContextProtocol { accountContext }

    init(_ context: AccountContext) {
        self.accountContext = context
    }

    var limits: SidebarLimits {
        let limits = accountContext.premiumLimits
        return SidebarLimits(dialog_filters_limit_default: limits.dialog_filters_limit_default, dialog_filters_limit_premium: limits.dialog_filters_limit_premium, dialog_filters_chats_limit_default: limits.dialog_filters_chats_limit_default, dialog_filters_chats_limit_premium: limits.dialog_filters_chats_limit_premium, community_invites_limit_default: limits.community_invites_limit_default, community_invites_limit_premium: limits.community_invites_limit_premium, communities_joined_limit_default: limits.communities_joined_limit_default, communities_joined_limit_premium: limits.communities_joined_limit_premium)
    }

    var filterPredicates: Signal<(ChatListFilter?) -> ChatListFilterPredicate?, NoError> {
        return communityFilterCategories(account: accountContext.account) |> map { categories in
            return { filter in chatListFilterPredicate(for: filter, communityCategories: categories) }
        }
    }

    func navigateToFilter(_ id: Int32) {
        navigateToChatListFilter(id, context: accountContext)
    }

    var folderDropTypes: [NSPasteboard.PasteboardType] {
        return [ChatListFolderDrop.pasteboardType]
    }

    func makeFolderDropTarget(view: LoomView, targets: @escaping () -> [(ChatListFilter, String, [String])], appearance: @escaping (String, () -> [CGImage?]) -> SidebarFolderDropAppearance?, selectionFrame: @escaping () -> (ChatListFilter, NSRect)?) -> any SidebarFolderDropTarget {
        return ChatListFolderDropTarget(context: accountContext, view: view, scrollId: "folders.list", horizontal: false, targets: targets, appearance: appearance, selectionFrame: selectionFrame)
    }

    func openPeerInfo(_ id: PeerId) {
        PeerInfoController.push(navigation: accountContext.bindings.rootNavigation(), context: accountContext, peerId: id)
    }

    func shareFolder(_ filter: ChatListFilter) {
        shareSharedFolder(context: accountContext, filter: filter)
    }

    func deleteSharedFolder(_ filter: ChatListFilter) {
        sidebarDeleteSharedFolder(accountContext, filter: filter)
    }

    func openSharedFolderLink(filter: ChatListFilter, link: ExportedChatFolderLink?, updated: @escaping (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void) {
        if let controller = ShareCloudFolderController(context: accountContext, filter: filter, link: link, updated: updated) {
            showModal(with: controller, for: accountContext.window)
        }
    }

    func peerCanBeSharedInFolder(_ peer: Peer) -> Bool {
        return sidebarPeerCanBeShared(peer)
    }

    func showPremiumLimit(_ limit: SidebarPremiumLimit) {
        sidebarPremiumLimit(accountContext, limit: limit)
    }

    func showFolderTagsPremium() {
        prem(with: PremiumBoardingController(context: accountContext, source: .folder_tags, openFeatures: true), for: accountContext.window)
    }

    func showInactiveChannels() {
        sidebarInactiveChannels(accountContext)
    }

    func copyToClipboard(_ text: String) {
        sidebarCopyToClipboard(text)
    }

    func alert(_ text: String) {
        sidebarAlert(accountContext, text: text)
    }

    func confirm(header: String?, information: String?, ok: String, cancel: String?, successHandler: @escaping () -> Void) {
        verifyAlert_button(for: accountContext.window, header: header ?? appName, information: information, ok: ok, cancel: cancel ?? L.alert.cancel, successHandler: { _ in successHandler() })
    }

    func category(for peerId: PeerId) -> ChatListFilterPeerCategories? {
        guard peerId.namespace._internalGetInt32Value() == ChatListFilterPeerCategories.Namespace else { return nil }
        return ChatListFilterPeerCategories(rawValue: Int32(peerId.id._internalGetInt64Value()))
    }

    func categoryPeer(_ category: ChatListFilterPeerCategories) -> Peer {
        return TelegramFilterCategory(category: category)
    }

    func selectPeers(defaultSelectedIds: Set<PeerId>, categories: [Peer], limit: Int, limitReachedText: String, callback: @escaping ([PeerId]) -> Signal<Never, NoError>) {
        let items = categories.map { ShareAdditionItem(peer: $0, status: "") }
        let additional = items.isEmpty ? nil : ShareAdditionItems(items: items, topSeparator: L.chatList.addTopSeparator, bottomSeparator: L.chatList.addBottomSeparator)
        if let modal = ShareModalController(SelectCallbackObject(accountContext, defaultSelectedIds: defaultSelectedIds, additionTopItems: additional, limit: limit, limitReachedText: limitReachedText, callback: callback)) {
            showModal(with: modal, for: accountContext.window)
        }
    }

    func applyInlineStickers(to text: NSMutableAttributedString, entities: [MessageTextEntity], isPremium: Bool, animated: Bool) {
        InlineStickerItem.apply(to: text, associatedMedia: [:], entities: entities, isPremium: isPremium, playPolicy: animated ? nil : .framesCount(1))
    }

    func image(_ image: SidebarImage) -> NSImage {
        return sidebarImage(image)
    }

    func folderImage(_ name: String) -> NSImage {
        return NSImage(named: name)!
    }

    func menuImage(_ image: SidebarMenuImage) -> ((NSColor, ContextMenuItem) -> AppMenuItemImageDrawable)? {
        switch image {
        case .menu_edit: return MenuAnimation.menu_edit.value
        case .menu_plus: return MenuAnimation.menu_plus.value
        case .menu_folder_read: return MenuAnimation.menu_folder_read.value
        case .menu_mute: return MenuAnimation.menu_mute.value
        case .menu_unmuted: return MenuAnimation.menu_unmuted.value
        case .menu_share: return MenuAnimation.menu_share.value
        case .menu_delete: return MenuAnimation.menu_delete.value
        case .menu_copy: return MenuAnimation.menu_copy.value
        }
    }

    func colorImage(_ color: NSColor, ring: Bool) -> CGImage {
        return ring ? generateRingImage(nameColor: .init(main: color)) : generateFillImage(nameColor: .init(main: color))
    }
}

private func sidebarCopyToClipboard(_ text: String) {
    copyToClipboard(text)
}
