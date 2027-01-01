import ChatListUI
import ChatModeTypes
import PlatformServices
import InAppSettings
import InputDataUI
import Foundation
import LoomApp
import FeatureScreensUI
import SwiftSignalKit
import TelegramCore
import TelegramUtils

extension ChatListFolderDropTarget: SidebarFolderDropTarget {}

public extension LeftSidebar {
    convenience init?(_ context: any AppAccountContext, filterData: Signal<FilterData, NoError>, frame: NSRect) {
        self.init(
            context,
            environment: context,
            filterData: filterData |> distinctUntilChanged(isEqual: { $0.tabs == $1.tabs && $0.filter.id == $1.filter.id }) |> map { SidebarState(tabs: $0.tabs, selectedFilterId: $0.filter == .allChats ? -1 : $0.filter.id) },
            badges: chatListFilterItems(engine: context.engine, accountManager: context.sharedContext.accountManager),
            isOtherUnread: accountBadgeCount(context.account, sharedContext: context.sharedContext, otherAccounts: true) |> map { $0 > 0 } |> distinctUntilChanged,
            frame: frame
        )
    }
}

public extension AppAccountContext {
    func sharingLimits(current: ChatListFilter, links: [ExportedChatFolderLink]?) -> Signal<(limitFilters: Bool, limitInvites: Bool), NoError> { shareFolderPremiumLimits(context: self, current: current, links: links) }
    func showComposeMenu() { mainShell?.showComposeMenu() }

    var communityCategories: Signal<[EnginePeer.Id: ChatListFilterPeerCategories], NoError> { communityFilterCategories(account: account) }
    func navigateToFilter(_ id: Int32) { mainShell?.selectChatFilter(id) }
    func makeFolderDropTarget(screen: LoomScreenController, targets: @escaping () -> [(ChatListFilter, String, [String])], appearance: @escaping (String, () -> [LoomPixelImage?]) -> SidebarFolderDropAppearance?, selectionFrame: @escaping () -> (ChatListFilter, NSRect)?) -> (any SidebarFolderDropTarget)? {
        ChatListFolderDropTarget(context: self, screen: screen, scrollId: "folders.list", horizontal: false, targets: targets, appearance: appearance, selectionFrame: selectionFrame)
    }
    func openPeerInfo(_ id: EnginePeer.Id) { openProfile(id) }
    func shareFolder(_ filter: ChatListFilter) { ChatListUI.shareSharedFolder(context: self, environment: self, filter: filter) }
    func deleteSharedFolder(_ filter: ChatListFilter) { ChatListUI.deleteSharedFolder(context: self, environment: self, filter: filter) }
    func openSharedFolderLink(filter: ChatListFilter, link: ExportedChatFolderLink?, updated: @escaping (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void) {
        LoomScreens.present("folder.sharelink", context: self, native: ["filter": filter, "link": link as Any, "updated": updated], window: window)
    }
    func peerCanBeSharedInFolder(_ peer: EnginePeer) -> Bool { ChatListUI.peerCanBeSharedInFolder(peer) }
    func showFolderTagsPremium() { showPremium(.folder_tags, features: true) }
    func selectPeers(defaultSelectedIds: Set<EnginePeer.Id>, categories: [TelegramFilterCategory], limit: Int, limitReachedText: String, callback: @escaping ([EnginePeer.Id]) -> Signal<Never, NoError>) {
        let items = categories.map { ShareAdditionItem(peer: $0, status: "") }
        let additional = items.isEmpty ? nil : ShareAdditionItems(items: items, topSeparator: L.chatList.addTopSeparator, bottomSeparator: L.chatList.addBottomSeparator)
        LoomScreens.present("share.modal", context: self, native: ["share": ChatSelection(self, .folder, selected: defaultSelectedIds, additional: additional, limit: limit, limitText: limitReachedText) { ids, _ in callback(ids) }], window: window)
    }
}
