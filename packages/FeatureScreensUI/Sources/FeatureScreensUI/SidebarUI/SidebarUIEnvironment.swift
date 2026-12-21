import AppAnalytics
import QuartzCore
import FeatureNavigation
import InputDataUI
import LocalAnimations
import LoomCore
import LoomAppKit; import Colors; import FoundationUtils
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public typealias SidebarFolderDropAppearance = (identity: AnyObject, selected: Bool, images: () -> [(CGImage?, CGImage?, CGImage?)])

public protocol SidebarFolderDropTarget: LoomHostDropTarget {}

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
    func makeFolderDropTarget(view: LoomView, targets: @escaping () -> [(ChatListFilter, String, [String])], appearance: @escaping (String, () -> [CGImage?]) -> SidebarFolderDropAppearance?, selectionFrame: @escaping () -> (ChatListFilter, NSRect)?) -> any SidebarFolderDropTarget
    func openPeerInfo(_ id: PeerId)
    func shareFolder(_ filter: ChatListFilter)
    func deleteSharedFolder(_ filter: ChatListFilter)
    func openSharedFolderLink(filter: ChatListFilter, link: ExportedChatFolderLink?, updated: @escaping (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void)
    func peerCanBeSharedInFolder(_ peer: Peer) -> Bool
    func showFolderTagsPremium()
    func selectPeers(defaultSelectedIds: Set<PeerId>, categories: [Peer], limit: Int, limitReachedText: String, callback: @escaping ([PeerId]) -> Signal<Never, NoError>)
}

private final class FolderEditorInit {
    let environment: SidebarUIEnvironment, filter: ChatListFilter, isNew: Bool
    init(_ environment: SidebarUIEnvironment, _ filter: ChatListFilter, _ isNew: Bool) {
        (self.environment, self.filter, self.isNew) = (environment, filter, isNew)
    }
}

private final class SidebarEnvBox { let environment: SidebarUIEnvironment; init(_ environment: SidebarUIEnvironment) { self.environment = environment } }

private let folderDefaultTitle = FeatureStrings("settings.folders.title")

func ChatListFilterFolderIconController(_ context: any AccountContextProtocol, select: @escaping (FolderIcon) -> Void) -> LoomScreenHost? {
    guard let loom = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    struct IconItem: Encodable { let id: Int; let image: String; let emoji: String? }
    let size = NSMakeSize(220, ceil(CGFloat(allSidebarFolderIcons.count) / 5) * 40 + 20)
    let icons = sidebarLoomValue(allSidebarFolderIcons.enumerated().map { IconItem(id: $0, image: $1.settingsImage, emoji: $1.emoticon.emoji) })
    let meta: [String: Value] = ["width": .double(Double(size.width)), "height": .double(Double(size.height))]
    guard let screen = LoomScreens.make(.bundled(id: "settings.folders.icon", bundle: .module), environment: loom, account: context, state: ["icons": icons], meta: meta, onResult: { value in
        if let index = value.asInt, allSidebarFolderIcons.indices.contains(index) { select(allSidebarFolderIcons[index]) }
    }) as? LoomScreenController else { return nil }
    screen.barHeight = 0
    screen._frameRect = NSRect(origin: .zero, size: size)
    return screen
}

public enum SidebarLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("settings.folders", bundle: .module, requiresAccount: true) { _, arguments in
            guard let environment = arguments.native("environment", as: SidebarUIEnvironment.self) else { return nil }
            let box = SidebarEnvBox(environment)
            return LoomScreenConfiguration(configure: { _ = ($0 as? LoomScreenController)?.hostObject("sidebarEnv") { box } })
        }
        LoomScreenRegistry.registerScreen("settings.folders.folder", bundle: .module, requiresAccount: true) { _, arguments in
            guard let environment = arguments.native("environment", as: SidebarUIEnvironment.self),
                  let filter = arguments.native("filter", as: ChatListFilter.self) else { return nil }
            let isNew = arguments.native("isNew", as: Bool.self) ?? false
            let initBox = FolderEditorInit(environment, filter, isNew)
            return LoomScreenConfiguration(title: isNew ? L.chatList.filterNewTitle : L.chatList.filterTitle, configure: {
                _ = ($0 as? LoomScreenController)?.hostObject("folderEditorInit") { initBox }
            })
        }
    }

    public static func host(_ context: any AccountContextProtocol) -> (
        filterPredicates: (LoomCall) -> Signal<(ChatListFilter?) -> ChatListFilterPredicate?, NoError>?,
        appearanceTick: () -> Signal<Void, NoError>,
        isPremium: () -> Bool,
        limits: () -> (chatsDefault: Int, chatsPremium: Int, sharedDefault: Int, sharedPremium: Int, invitesDefault: Int, invitesPremium: Int),
        iconInfo: (ChatListFilter) -> (image: String, width: Int, tagColor: String),
        swatches: () -> [(Int, String)],
        categoryPeer: (ChatListFilterPeerCategories) -> Peer,
        categoryForPeer: (PeerId) -> ChatListFilterPeerCategories?,
        defaultTitle: (String, Bool, Bool) -> String,
        openEditor: (ChatListFilter, Bool, LoomCall) -> Void,
        menuAction: (String, ChatListFilter, LoomCall) -> Void,
        showLimit: (String, LoomCall) -> Void,
        showTagsPremium: (LoomCall) -> Void,
        deleteShared: (ChatListFilter, LoomCall) -> Void,
        showInactiveChannels: (LoomCall) -> Void,
        peerCanBeShared: (Peer, LoomCall) -> Bool,
        openPeerInfo: (PeerId, LoomCall) -> Void,
        openSharedLink: (ChatListFilter, ExportedChatFolderLink?, LoomCall, @escaping (ExportedChatFolderLink, ExportedChatFolderLink?) -> Void) -> Void,
        pickIcon: (String, LoomCall, @escaping (String?) -> Void) -> Void,
        selectPeers: (Set<PeerId>, [Peer], Int, Bool, LoomCall, @escaping ([PeerId]) -> Void) -> Void,
        initialEditor: (LoomCall) -> (filter: ChatListFilter, isNew: Bool)?,
        sidebarEntry: (LoomCall, Int32) -> (filter: ChatListFilter, selected: Bool)?,
        sidebarSelect: (ChatListFilter, Bool, LoomCall) -> Void,
        sidebarEdit: (LoomCall) -> Void
    ) {
        let sidebar: (LoomCall) -> LeftSidebarSession? = { $0.ownerScreen?.hostObject("foldersSidebar") }
        let env: (LoomCall) -> SidebarUIEnvironment? = {
            ($0.ownerScreen?.hostObject("sidebarEnv") as SidebarEnvBox?)?.environment
                ?? ($0.ownerScreen?.hostObject("folderEditorInit") as FolderEditorInit?)?.environment
                ?? sidebar($0)?.environment
        }
        return (
            filterPredicates: { call in
                guard let preds = env(call)?.filterPredicates else { return nil }
                return combineLatest(preds, FeatureHiddenChatsHooks.context(for: context.account).visibility) |> map { p, v in
                    { filter in p(filter.map { v.isPrivate ? $0 : (v.apply(to: $0) ?? $0) }) }
                }
            },
            appearanceTick: { appearanceSignal |> map { _ in } },
            isPremium: { context.isPremium },
            limits: {
                let l = context.premiumLimits
                return (l.dialog_filters_chats_limit_default, l.dialog_filters_chats_limit_premium, l.communities_joined_limit_default, l.communities_joined_limit_premium, l.community_invites_limit_default, l.community_invites_limit_premium)
            },
            iconInfo: { filter in
                let icon = FolderIcon(filter)
                let color = filter.data?.color.map { String(format: "#%06x", theme.colors.peerColors(Int($0.rawValue)).bottom.rgb) } ?? ""
                return (icon.settingsImage, Int(sidebarFolderImage(icon.emoticon.iconName).size.width), color)
            },
            swatches: { (0..<7).map { ($0, theme.colors.peerColors($0).bottom.hexString) } },
            categoryPeer: { TelegramFilterCategory(category: $0) },
            categoryForPeer: sidebarCategory(for:),
            defaultTitle: { folderDefaultTitle(["category": .string($0), "excludeRead": .bool($1), "excludeMuted": .bool($2)]) },
            openEditor: { filter, isNew, call in
                guard let e = env(call) else { return }
                LoomScreens.open("settings.folders.folder", context: context, native: ["environment": e, "filter": filter, "isNew": isNew], presentation: .push)
            },
            menuAction: { action, filter, call in
                guard let e = env(call), let menu = SidebarMenuAction(rawValue: action) else { return }
                performFilterMenuAction(menu, filter: filter, context: context, environment: e)
            },
            showLimit: { kind, _ in
                let limit: PremiumLimitKind = switch kind {
                case "sharedFolders": .sharedFolders
                case "sharedInvites": .sharedInvites
                case "channels": .channels
                default: .folders
                }
                AppActions.perform(.featureShowPremiumLimit, context, (limit, nil))
            },
            showTagsPremium: { env($0)?.showFolderTagsPremium() },
            deleteShared: { env($1)?.deleteSharedFolder($0) },
            showInactiveChannels: { _ in AppActions.perform(.featureShowInactiveChannels, context, (.join, nil)) },
            peerCanBeShared: { env($1)?.peerCanBeSharedInFolder($0) ?? false },
            openPeerInfo: { env($1)?.openPeerInfo($0) },
            openSharedLink: { filter, link, call, updated in env(call)?.openSharedFolderLink(filter: filter, link: link, updated: updated) },
            pickIcon: { anchor, call, select in
                guard let view = call.origin as? LoomView, let c = ChatListFilterFolderIconController(context, select: { select($0.emoticon.emoji) }) else { return }
                LoomPopovers.show(c, in: view, element: anchor, edge: .minX, inset: NSMakePoint(0, -45))
            },
            selectPeers: { selected, categories, limit, include, call, done in
                let text = include ? L.chatList.filterIncludeLimitReachedNew(limit) : L.chatList.filterExcludeLimitReachedNew(limit)
                env(call)?.selectPeers(defaultSelectedIds: selected, categories: categories, limit: limit, limitReachedText: text) { done($0); return .complete() }
            },
            initialEditor: { ($0.ownerScreen?.hostObject("folderEditorInit") as FolderEditorInit?).map { ($0.filter, $0.isNew) } },
            sidebarEntry: { sidebar($0)?.entry(.string(String($1))) },
            sidebarSelect: { filter, selected, call in
                if !selected { Analytics.shared.send(AnalyticsEvents.chatListFolderSelect(folderKind: filter == .allChats ? .allChats : .custom, via: .click)) }
                env(call)?.navigateToFilter(filter.sidebarId)
            },
            sidebarEdit: { call in
                guard let e = env(call), (context.bindings.rootNavigation().controller as? LoomScreenController)?.screenId != "settings.folders" else { return }
                LoomScreens.open("settings.folders", context: context, native: ["environment": e], presentation: .push)
            }
        )
    }
}
