import PlatformServices
import Foundation
import AppAnalytics
import FeatureNavigation
import HiddenChats
import InputDataUI
import LocalAnimations
import LoomCore
import Colors; import FoundationUtils
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

public typealias SidebarFolderDropAppearance = (identity: AnyObject, selected: Bool, images: () -> [(LoomPixelImage?, LoomPixelImage?, LoomPixelImage?)])

public protocol SidebarFolderDropTarget: PlatformDropHandler {}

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
    var filterPredicates: Signal<(ChatListFilter?) -> ChatListFilterPredicate?, NoError> { get }
    func navigateToFilter(_ id: Int32)
    func makeFolderDropTarget(view: LoomView, targets: @escaping () -> [(ChatListFilter, String, [String])], appearance: @escaping (String, () -> [LoomPixelImage?]) -> SidebarFolderDropAppearance?, selectionFrame: @escaping () -> (ChatListFilter, NSRect)?) -> any SidebarFolderDropTarget
    func openPeerInfo(_ id: PeerId)
    func shareFolder(_ filter: ChatListFilter)
    func deleteSharedFolder(_ filter: ChatListFilter)
    func openSharedFolderLink(filter: ChatListFilter, link: ExportedChatFolderLink?, updated: @escaping (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void)
    func peerCanBeSharedInFolder(_ peer: Peer) -> Bool
    func showFolderTagsPremium()
    func selectPeers(defaultSelectedIds: Set<PeerId>, categories: [Peer], limit: Int, limitReachedText: String, callback: @escaping ([PeerId]) -> Signal<Never, NoError>)
}
