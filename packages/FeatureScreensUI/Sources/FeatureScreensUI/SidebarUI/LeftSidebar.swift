import PlatformServices
import AppAnalytics
import Foundation
import HiddenChats
import InAppSettings
import InputDataUI
import InlineStickerLayer
import LocalAnimations
import LoomCore
import LoomTelegramAPI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils
import FoundationUtils

final class LeftSidebarSession: LoomAppDataHost {
    weak var environment: SidebarUIEnvironment?
    weak var context: (any AccountContextProtocol)?
    var state = SidebarState(tabs: [], selectedFilterId: -1)
    init(environment: SidebarUIEnvironment? = nil) { self.environment = environment }

    func folderDropTargets(in view: LoomView) -> [(ChatListFilter, String, [String])] {
        let badges = Set(view.elements(where: { $0.style.id.hasPrefix("folder.badge.") }).map(\.style.id))
        return state.tabs.map { filter in
            let id = String(filter.sidebarId), badge = "folder.badge." + id
            return (filter, "folder." + id, ["folder.icon." + id, badges.contains(badge) ? badge : "", "folder.title." + id])
        }
    }
    func selectedFolderFrame(in view: LoomView) -> (ChatListFilter, NSRect)? {
        guard let selectedId = view.runtime.value(of: "selectedElementId")?.text, !selectedId.isEmpty,
              let row = view.element(id: selectedId), let filter = state.tabs.first(where: { "folder.\($0.sidebarId)" == selectedId }) else { return nil }
        return (filter, view.convert(view.renderedFrame(row), to: nil))
    }
    func entry(_ id: Int32) -> ChatListFilter? { state.tabs.first { $0.sidebarId == id } }
    func select(_ id: Int32, alreadyOpen: Bool) {
        guard let filter = entry(id) else { return }
        if !alreadyOpen { Analytics.shared.send(AnalyticsEvents.chatListFolderSelect(folderKind: filter == .allChats ? .allChats : .custom, via: .click)) }
        environment?.navigateToFilter(id)
    }

    func perform(_ request: LoomActionRequest, call _: LoomCall) {
        guard let context, let environment else { return }
        switch request.fields {
        case .foldersSidebarSelect(let id, let alreadyOpen): Int32(id).map { select($0, alreadyOpen: alreadyOpen) }
        case .foldersSidebarPerform(let id, let action):
            guard let filter = Int32(id).flatMap(entry), let action = SidebarMenuAction(rawValue: action) else { return }
            performFilterMenuAction(action, filter: filter, context: context, environment: environment)
        case .foldersSidebarMove(let from, let to): _ = context.engine.peers.updateChatListFiltersInteractively { movingFolder(in: $0, from: from, to: to) }.start()
        case .foldersSidebarEdit:
            guard (context.bindings.rootNavigation().controller as? LoomScreenController)?.screenId != "settings.folders" else { return }
            performFilterMenuAction(.editFolders, filter: .allChats, context: context, environment: environment)
        default: break
        }
    }
    func write(_ request: LoomWriteRequest, call: LoomCall) {
        guard case let .foldersSidebarAllMuted(id) = request.fields, let context, let data = Int32(id).flatMap(entry)?.data else { return call.reply(false) }
        let visible = data.includePeers.peers.filter(HiddenChatsContext.context(for: context.account).current.allowsActivity(from:))
        call.onCancel((PeerMuteRules.allMuted(context.account.postbox, peerIds: visible, serverNow: PeerMuteRules.serverNow(timeDifference: context.timeDifference)) |> deliverOnMainQueue).start(next: { call.reply(.bool($0)) }).dispose)
    }
}

private struct SidebarRowRecord: Encodable {
    let id: String, icon: String, title: String, hasUnmutedUnread: Bool
    let entities: [SidebarEmoji], animated: Bool, all: Bool, shared: Bool, plain: Bool
    let unread: Int, iw: Double, ih: Double
}

private func sidebarFolderRow(_ folder: ChatListFilter, badge: ChatListFilterBadge?) -> Value {
    let icon = FolderIcon(folder).emoticon.iconName, iconSize = sidebarFolderImage(icon).size, data = folder.data
    return sidebarLoomValue(SidebarRowRecord(
        id: String(folder.sidebarId), icon: icon, title: folder.title, hasUnmutedUnread: badge?.hasUnmutedUnread == true,
        entities: folder.entities.compactMap(SidebarEmoji.init), animated: folder.enableAnimations,
        all: data == nil, shared: data?.isShared == true, plain: folder.hasExplicitChatsOnly,
        unread: badge?.count ?? 0, iw: Double(iconSize.width), ih: Double(iconSize.height)
    ))
}

enum SidebarMenuAction: String { case edit, editFolders, addChats, markRead, mute, unmute, share, delete }

extension ChatListFilter {
    var hasExplicitChatsOnly: Bool {
        guard let data else { return false }
        return data.categories.isEmpty && !data.excludeRead && !data.excludeMuted && !data.excludeArchived
            && data.excludePeers.isEmpty && !data.includePeers.peers.isEmpty
    }
}

private func readAllInFilter(_ filter: ChatListFilter?, context: any AccountContextProtocol, environment: SidebarUIEnvironment) {
    _ = (environment.filterPredicates |> take(1) |> mapToSignal { predicateForFilter -> Signal<Never, NoError> in
        guard var predicate = predicateForFilter(filter) else { return .complete() }
        let visibility = HiddenChatsContext.context(for: context.account).current
        if !visibility.isPrivate { predicate.excludePeerIds.formUnion(visibility.hiddenPeerIds) }
        let items: [(EngineChatList.Group, ChatListFilterPredicate?)] = [(.root, predicate)] + predicate.includeAdditionalPeerGroupIds.map { (EngineChatList.Group($0), predicate) }
        return context.engine.messages.markAllChatsAsReadInteractively(items: items)
    }).start()
}

public func filterContextMenuItems(_ filter: ChatListFilter, unreadCount: Int?, includeAllMuted: Bool? = nil, context: any AccountContextProtocol, environment: SidebarUIEnvironment) -> [ContextMenuItem] {
    let data: Value = ["all": .bool(filter.isAllChats), "shared": .bool(filter.data?.isShared == true), "unread": .int(unreadCount ?? 0),
                       "plain": .bool(filter.hasExplicitChatsOnly && includeAllMuted != nil), "muted": .bool(includeAllMuted == true), "compact": .bool(LoomSkinHost.token("folderSettingsLayout", screen: "sidebar.folder.menu") == 1)]
    return LoomMenuHost.items("sidebar.folder.menu", bundle: .module, data: data) { id in
        guard let action = SidebarMenuAction(rawValue: id.text) else { return }
        performFilterMenuAction(action, filter: filter, context: context, environment: environment)
    }
}

func performFilterMenuAction(_ action: SidebarMenuAction, filter: ChatListFilter, context: any AccountContextProtocol, environment: SidebarUIEnvironment) {
    let data = filter.data
    switch action {
    case .edit: LoomScreens.open("settings.folders.folder", context: context, native: ["environment": environment, "filter": filter])
    case .editFolders: LoomScreens.open("settings.folders", context: context, native: ["environment": environment], presentation: .push)
    case .addChats:
        guard let data else { return }
        environment.pickFolderPeers(data, context: context) { update in
            context.engine.peers.updateChatListFiltersInteractively { filters in
                filters.map { stored in stored.sidebarId == filter.sidebarId ? stored.data.map { stored.withUpdatedData(update($0)) } ?? stored : stored }
            } |> ignoreValues
        }
    case .markRead: readAllInFilter(filter, context: context, environment: environment)
    case .mute, .unmute:
        if let data { _ = context.engine.peers.updateMultiplePeerMuteSettings(peerIds: data.includePeers.peers, muted: action == .mute).start() }
    case .share: environment.shareFolder(filter)
    case .delete:
        if filter.data?.isShared == true { environment.deleteSharedFolder(filter) } else {
            LoomAppUI.ask(L.chatList.filterConfirmRemoveText, title: L.chatList.filterConfirmRemoveHeader, ok: L.chatList.filterConfirmRemoveOK, cancel: L.alert.cancel, for: context.window) { answer in
                if answer.ok { _ = context.engine.peers.updateChatListFiltersInteractively { $0.filter { $0.sidebarId != filter.sidebarId } }.start() }
            }
        }
    }
}

public final class LeftSidebar {
    public let controller: LoomScreenController
    private let session = LeftSidebarSession()
    private var dropArtwork: [String: SidebarFolderDropArtwork] = [:], dropWidth: CGFloat = 0
    private let firstRows = Promise<Bool>(), disposable = MetaDisposable()
    private var rows: [Value] = [], premium = false
    private var facts = SidebarWindowFacts(atLeadingEdge: true, underWindowButtons: true, fullScreen: false, skinTitlebar: false)
    private var editIconName = ""
    private var pushed: Value?, folderDrop: (any SidebarFolderDropTarget)?, folderDropHost: AnyObject?
    public var ready: Signal<Bool, NoError> { firstRows.get() |> take(1) }
    static func folderImages(_ context: any AccountContextProtocol, fallback: LoomImageSource?) -> any LoomPeerAvatarSource {
        let images = LoomPeerAvatars.make(account: context.account, fallback: fallback)
        images.inlineEmoji = { [weak context] id, size, tint in
            guard let context else { return nil }
            let still = id.hasSuffix(":still")
            return LoomAnimatedEmoji.make(still ? String(id.dropLast(":still".count)) : id, size: size, tint: tint, context: context, animated: !still)
        }
        return images
    }
    public init?(_ context: any AccountContextProtocol, environment: SidebarUIEnvironment, filterData: Signal<SidebarState, NoError>, badges: Signal<ChatListFilterBadges, NoError>, frame: NSRect) {
        guard let provider = context as? LoomUIContextProviding else { return nil }
        let images = LoomPickedImages(limit: 1, fallback: Self.folderImages(context, fallback: provider.loomImages))
        (session.environment, session.context) = (environment, context)
        guard let screen = LoomScreens.make(.bundled(id: "sidebar.folders", bundle: .module), environment: provider.loomUI, account: context as AnyObject, images: images) as? LoomScreenController else { return nil }
        self.controller = screen
        _ = screen.hostObject("foldersSidebar") { session }
        screen._frameRect = frame
        screen.barHeight = 0
        screen.onEvent = { [weak screen, weak environment] name, args in
            switch name {
            case "compose": environment?.showComposeMenu()
            case "drawer": LoomSkinHost.slot?("chatList.leading", context)
            case "pane":
                guard let screen, let top = args.first?.asFiniteDouble, screen.insets.top != CGFloat(top) else { return }
                screen.insets = NSEdgeInsets(top: CGFloat(top), left: 0, bottom: 0, right: 0)
                screen.view.superview?.needsLayout = true
            default: break
            }
        }
        screen.loadViewIfNeeded()
        if let view = screen.loomView {
            view.preferLayerBackedListRendering()
            let drop = environment.makeFolderDropTarget(
                view: view, targets: { [weak self, weak view] in view.map { self?.session.folderDropTargets(in: $0) ?? [] } ?? [] },
                appearance: { [weak self, weak view] id, snapshots in
                    guard let view else { return nil }
                    return self?.folderDropAppearance(id, view: view, snapshots: snapshots)
                },
                selectionFrame: { [weak self, weak view] in view.flatMap { self?.session.selectedFolderFrame(in: $0) } }
            )
            (folderDrop, folderDropHost) = (drop, Hosts.current.acceptDrops(drop, on: view))
            view.onHostHide = { [weak drop] in drop?.exit() }
            view.onWindowChange = { [weak drop] change in if case .attachment(nil) = change { drop?.exit() } }
        }
        let signal = combineLatest(queue: .mainQueue(), filterData, badges, appearanceSignal)
        var first = true
        disposable.set(signal.start(next: { [weak self] state, badges, _ in
            guard let self else { return }
            self.session.state = state
            self.premium = context.isPremium
            self.dropArtwork.removeAll()
            self.rows = state.tabs.map { sidebarFolderRow($0, badge: badges.count(for: $0)) }
            self.editIconName = images.add(theme.icons[.folders_sidebar_edit])
            self.push(animated: !first)
            if first { self.firstRows.set(.single(true)) }
            first = false
        }))
    }
    deinit {
        disposable.dispose()
        folderDrop?.exit()
    }
    private func folderDropAppearance(_ id: String, view: LoomView, snapshots: () -> [LoomPixelImage?]) -> SidebarFolderDropAppearance? {
        if dropWidth != view.bounds.width {
            dropWidth = view.bounds.width
            dropArtwork.removeAll()
        }
        if dropArtwork[id] == nil { dropArtwork[id] = SidebarFolderDropArtwork(id: id, view: view, snapshots: snapshots) }
        guard let artwork = dropArtwork[id] else { return nil }
        return (artwork, artwork.selected, { artwork.images })
    }

    public func setWindowFacts(_ facts: SidebarWindowFacts, animated: Bool) {
        guard self.facts != facts else { return }
        self.facts = facts
        push(animated: animated)
    }
    private func push(animated: Bool) {
        let view = controller.loomView
        let value = Value.record(LoomRecord([
            "scale": .double(Double(System.backingScale)), "rows": .list(rows), "selectedId": .string(String(session.state.selectedFilterId)), "premium": .bool(premium), "editIcon": .string(editIconName),
            "edge": .bool(facts.atLeadingEdge), "under": .bool(facts.underWindowButtons), "full": .bool(facts.fullScreen),
            "skinBar": .bool(facts.skinTitlebar), "drawer": .bool(LoomSkinHost.slots.contains("chatList.leading")),
            "tokens": LoomSkinHost.chat?.tokens ?? .record(LoomRecord()),
            "animated": .bool(animated && view?.window?.isVisible == true && view?.inLiveResize != true),
        ]))
        guard value != pushed else { return }
        pushed = value
        withoutLayerActions(unless: animated) {
            _ = controller.handle("update", [value])
            view?.updateNow()
        }
    }
}
