import ChatListUI
import ChatModeTypes
import QuartzCore
import InputDataUI
import LoomUI
import Postbox
import PremiumUI
import FeatureScreensUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import LoomAppKit; import TelegramTheme

extension ChatListFolderDropTarget: SidebarFolderDropTarget {}

extension LeftSidebar {
    convenience init?(_ context: AccountContext, filterData: Signal<FilterData, NoError>, frame: NSRect) {
        self.init(
            context,
            environment: context,
            filterData: filterData |> distinctUntilChanged(isEqual: { $0.tabs == $1.tabs && $0.filter.id == $1.filter.id }) |> map { SidebarState(tabs: $0.tabs, selectedFilterId: $0.filter.id) },
            badges: chatListFilterItems(engine: context.engine, accountManager: context.sharedContext.accountManager),
            frame: frame
        )
    }
}

extension AccountContext: SidebarUIEnvironment {
    func showComposeMenu() {
        bindings.mainViewController?.chatList.pane.showComposeMenu()
    }

    var filterPredicates: Signal<(ChatListFilter?) -> ChatListFilterPredicate?, NoError> {
        communityFilterCategories(account: account) |> map { categories in
            { filter in chatListFilterPredicate(for: filter, communityCategories: categories) }
        }
    }

    func navigateToFilter(_ id: Int32) { selectChatFilter(id) }

    func selectChatFilter(_ id: Int32?) {
        guard let main = bindings.mainViewController else { return }
        main.chatList.updateFilter { $0.withUpdatedFilterId(id) }
        let rootNavigation = bindings.rootNavigation()
        main.showChatList()
        main.navigation.close(animated: true)
        if layout == .single { rootNavigation.close(animated: true) }
    }

    func makeFolderDropTarget(view: LoomView, targets: @escaping () -> [(ChatListFilter, String, [String])], appearance: @escaping (String, () -> [CGImage?]) -> SidebarFolderDropAppearance?, selectionFrame: @escaping () -> (ChatListFilter, NSRect)?) -> any SidebarFolderDropTarget {
        ChatListFolderDropTarget(context: self, view: view, scrollId: "folders.list", horizontal: false, targets: targets, appearance: appearance, selectionFrame: selectionFrame)
    }

    func openPeerInfo(_ id: PeerId) {
        PeerInfoSession.push(navigation: bindings.rootNavigation(), context: self, peerId: id)
    }

    func shareFolder(_ filter: ChatListFilter) {
        ChatListUI.shareSharedFolder(context: self, environment: self, filter: filter)
    }

    func deleteSharedFolder(_ filter: ChatListFilter) {
        ChatListUI.deleteSharedFolder(context: self, environment: self, filter: filter)
    }

    func openSharedFolderLink(filter: ChatListFilter, link: ExportedChatFolderLink?, updated: @escaping (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void) {
        LoomScreens.present("folder.sharelink", context: self, native: ["filter": filter, "link": link as Any, "updated": updated], window: window)
    }

    func peerCanBeSharedInFolder(_ peer: Peer) -> Bool {
        ChatListUI.peerCanBeSharedInFolder(peer)
    }

    func showFolderTagsPremium() {
        prem(with: LoomScreens.controller("premium.boarding", context: self, state: ["sourceName": "folderTags", "openFeatures": .bool(true)]), for: window)
    }

    func selectPeers(defaultSelectedIds: Set<PeerId>, categories: [Peer], limit: Int, limitReachedText: String, callback: @escaping ([PeerId]) -> Signal<Never, NoError>) {
        let items = categories.map { ShareAdditionItem(peer: $0, status: "") }
        let additional = items.isEmpty ? nil : ShareAdditionItems(items: items, topSeparator: L.chatList.addTopSeparator, bottomSeparator: L.chatList.addBottomSeparator)
        LoomScreens.present("share.modal", context: self, native: ["share": SelectCallbackObject(self, defaultSelectedIds: defaultSelectedIds, additionTopItems: additional, limit: limit, limitReachedText: limitReachedText, callback: callback)], window: window)
    }
}
