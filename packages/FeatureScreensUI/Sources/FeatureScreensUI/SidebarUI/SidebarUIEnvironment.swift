import InputDataUI
import PlatformServices
import Foundation
import LoomApp
import SwiftSignalKit
import TelegramCore
import TelegramUtils

public typealias SidebarFolderDropAppearance = (identity: AnyObject, selected: Bool, images: () -> [(LoomPixelImage?, LoomPixelImage?, LoomPixelImage?)])

public protocol SidebarFolderDropTarget: AnyObject {
    func handle(_ event: String, _ args: [Value])
    func exit()
}

public struct SidebarState {
    public let tabs: [ChatListFilter], selectedFilterId: Int32
    public init(tabs: [ChatListFilter], selectedFilterId: Int32) { (self.tabs, self.selectedFilterId) = (tabs, selectedFilterId) }
}

public struct SidebarWindowFacts: Equatable {
    public var atLeadingEdge, underWindowButtons, fullScreen, skinTitlebar: Bool
    public init(atLeadingEdge: Bool, underWindowButtons: Bool, fullScreen: Bool, skinTitlebar: Bool) {
        (self.atLeadingEdge, self.underWindowButtons) = (atLeadingEdge, underWindowButtons)
        (self.fullScreen, self.skinTitlebar) = (fullScreen, skinTitlebar)
    }
}

public protocol SidebarUIEnvironment: AnyObject {
    func showComposeMenu()
    var communityCategories: Signal<[EnginePeer.Id: ChatListFilterPeerCategories], NoError> { get }
    func navigateToFilter(_ id: Int32)
    func makeFolderDropTarget(screen: LoomScreenController, targets: @escaping () -> [(ChatListFilter, String, [String])], appearance: @escaping (String, () -> [LoomPixelImage?]) -> SidebarFolderDropAppearance?, selectionFrame: @escaping () -> (ChatListFilter, NSRect)?) -> (any SidebarFolderDropTarget)?
    func openPeerInfo(_ id: EnginePeer.Id)
    func shareFolder(_ filter: ChatListFilter)
    func deleteSharedFolder(_ filter: ChatListFilter)
    func openSharedFolderLink(filter: ChatListFilter, link: ExportedChatFolderLink?, updated: @escaping (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void)
    func peerCanBeSharedInFolder(_ peer: EnginePeer) -> Bool
    func showFolderTagsPremium()
    func selectPeers(defaultSelectedIds: Set<EnginePeer.Id>, categories: [TelegramFilterCategory], limit: Int, limitReachedText: String, callback: @escaping ([EnginePeer.Id]) -> Signal<Never, NoError>)
}
