import ChatListUI
import ChatModeTypes
import PlatformServices
import InAppSettings
import InputDataUI
import LoomCore
import LoomUI
import Postbox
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
            frame: frame
        )
    }
}

public extension AppAccountContext {
    func sharingLimits(current: ChatListFilter, links: [ExportedChatFolderLink]?) -> Signal<(limitFilters: Bool, limitInvites: Bool), NoError> { shareFolderPremiumLimits(context: self, current: current, links: links) }
    func showComposeMenu() { mainShell?.showComposeMenu() }

    var filterPredicates: Signal<(ChatListFilter?) -> ChatListFilterPredicate?, NoError> {
        communityFilterCategories(account: account) |> map { categories in
            { filter in chatListFilterPredicate(for: filter, communityCategories: categories) }
        }
    }
    func navigateToFilter(_ id: Int32) { mainShell?.selectChatFilter(id) }
    func makeFolderDropTarget(view: LoomView, targets: @escaping () -> [(ChatListFilter, String, [String])], appearance: @escaping (String, () -> [LoomPixelImage?]) -> SidebarFolderDropAppearance?, selectionFrame: @escaping () -> (ChatListFilter, NSRect)?) -> any SidebarFolderDropTarget {
        ChatListFolderDropTarget(context: self, view: view, scrollId: "folders.list", horizontal: false, targets: targets, appearance: appearance, selectionFrame: selectionFrame)
    }
    func openPeerInfo(_ id: PeerId) { openProfile(id) }
    func shareFolder(_ filter: ChatListFilter) { ChatListUI.shareSharedFolder(context: self, environment: self, filter: filter) }
    func deleteSharedFolder(_ filter: ChatListFilter) { ChatListUI.deleteSharedFolder(context: self, environment: self, filter: filter) }
    func openSharedFolderLink(filter: ChatListFilter, link: ExportedChatFolderLink?, updated: @escaping (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void) {
        LoomScreens.present("folder.sharelink", context: self, native: ["filter": filter, "link": link as Any, "updated": updated], window: window)
    }
    func peerCanBeSharedInFolder(_ peer: Peer) -> Bool { ChatListUI.peerCanBeSharedInFolder(EnginePeer(peer)) }
    func showFolderTagsPremium() { showPremium(.folder_tags, features: true) }
    func selectPeers(defaultSelectedIds: Set<PeerId>, categories: [Peer], limit: Int, limitReachedText: String, callback: @escaping ([PeerId]) -> Signal<Never, NoError>) {
        let items = categories.map { ShareAdditionItem(peer: $0, status: "") }
        let additional = items.isEmpty ? nil : ShareAdditionItems(items: items, topSeparator: L.chatList.addTopSeparator, bottomSeparator: L.chatList.addBottomSeparator)
        LoomScreens.present("share.modal", context: self, native: ["share": SelectCallbackObject(self, defaultSelectedIds: defaultSelectedIds, additionTopItems: additional, limit: limit, limitReachedText: limitReachedText, callback: callback)], window: window)
    }
}
