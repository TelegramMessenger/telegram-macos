import Cocoa
import TelegramContext
import TelegramTheme
import TelegramUtils
import Localization

import InputDataUI

import TGUIKit
import Postbox
import SwiftSignalKit
import TelegramCore
import InAppSettings
import LoomCore
import LoomUI
import HiddenChats

private func readAllInFilter(_ filter: ChatListFilter?, context: any AccountContextProtocol, environment: SidebarUIEnvironment) {
    let _ = (environment.filterPredicates
    |> take(1)
    |> mapToSignal { predicateForFilter -> Signal<Never, NoError> in
        guard var filterPredicate = predicateForFilter(filter) else {
            return .complete()
        }
        let visibility = HiddenChatsContext.context(for: context.account).current
        if !visibility.isPrivate {
            filterPredicate.excludePeerIds.formUnion(visibility.hiddenPeerIds)
        }
        var items: [(groupId: EngineChatList.Group, filterPredicate: ChatListFilterPredicate?)] = [(.root, filterPredicate)]
        for groupId in filterPredicate.includeAdditionalPeerGroupIds {
            items.append((EngineChatList.Group(groupId), filterPredicate))
        }
        return context.engine.messages.markAllChatsAsReadInteractively(items: items)
    }).start()
}

public func filterContextMenuItems(_ filter: ChatListFilter, unreadCount: Int?, includeAllMuted: Bool? = nil, context: any AccountContextProtocol, environment: SidebarUIEnvironment) -> [ContextMenuItem] {
    return sidebarMenuItems(filter: filter, unreadCount: unreadCount, includeAllMuted: includeAllMuted, image: environment.menuImage, perform: { action in
        performFilterMenuAction(action, filter: filter, context: context, environment: environment)
    })
}

func performFilterMenuAction(_ action: SidebarMenuAction, filter: ChatListFilter, context: any AccountContextProtocol, environment: SidebarUIEnvironment) {
    var data = filter.data
    switch action {
    case .edit:
        if let controller = ChatListFilterController(context: context, environment: environment, filter: filter) {
            context.bindings.rootNavigation().push(controller)
        }
    case .editFolders:
        context.bindings.rootNavigation().push(ChatListFiltersListController(context: context, environment: environment))
    case .addChats:
        guard let current = data else { return }
        let pickerVisibility = HiddenChatsContext.context(for: context.account).current
        environment.selectPeers(defaultSelectedIds: Set(current.includePeers.peers.filter { pickerVisibility.allowsActivity(from: $0) }), categories: [], limit: 100, limitReachedText: L.chatList.filterIncludeLimitReached, callback: { peerIds in
            return context.engine.peers.updateChatListFiltersInteractively({ filters in
                var filters = filters
                guard var updated = data else { return filters }
                let visibility = HiddenChatsContext.context(for: context.account).current
                updated = sidebarMenuAddingPeers(updated, peerIds: peerIds, keepsUnlisted: { !visibility.isVisible($0) })
                data = updated
                let filter = filter.withUpdatedData(updated)
                if let index = filters.firstIndex(where: { $0.sidebarId == filter.sidebarId }) {
                    filters[index] = filter
                }
                return filters
            }) |> ignoreValues
        })
    case .markRead:
        readAllInFilter(filter, context: context, environment: environment)
    case let .mute(muted):
        guard let data = data else { return }
        _ = context.engine.peers.updateMultiplePeerMuteSettings(peerIds: data.includePeers.peers, muted: muted).start()
    case .share:
        environment.shareFolder(filter)
    case .delete:
        if filter.data?.isShared == true {
            environment.deleteSharedFolder(filter)
        } else {
            environment.confirmFolderAction(header: L.chatList.filterConfirmRemoveHeader, information: L.chatList.filterConfirmRemoveText, ok: L.chatList.filterConfirmRemoveOK, successHandler: {
                _ = context.engine.peers.updateChatListFiltersInteractively({ filters in
                    var filters = filters
                    filters.removeAll(where: { $0.sidebarId == filter.sidebarId })
                    return filters
                }).start()
            })
        }
    }
}

public final class LeftSidebarView: LiquidGlassView {
    fileprivate var environment: SidebarUIEnvironment?
    fileprivate let edit = ImageButton()
    fileprivate let session = LeftSidebarSession()
    private var screen: LoomEmbeddedScreen?
    private var images: LeftSidebarImages?
    private var record: [String: Value] = [:]
    private var pushed: Value?
    private var contentHeight: CGFloat = 0
    private var folderDrop: (any SidebarFolderDropTarget)?

    var loomView: LoomView? {
        screen?.view
    }

    private static var glassCornerRadius: CGFloat {
        if #available(macOS 26.0, *) {
            return 20
        }
        return 8
    }
    public static let inset = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 0)
    public static let windowButtonsSpacing: CGFloat = 30

    private var topContentInset: CGFloat = windowButtonsSpacing

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect, cornerRadius: LeftSidebarView.glassCornerRadius, hasShadow: false, hasBorder: true, tintAlpha: 0.65)

        backgroundColor = .clear

        addSubview(edit)

        edit.autohighlight = false
        edit.scaleOnClick = true
        edit.setAccessibilityLabel(L.chatList.filterEditFilters)

        updateLocalizationAndTheme(theme: theme)
    }

    fileprivate func install(context: any AccountContextProtocol, environment: SidebarUIEnvironment) {
        guard screen == nil, let loom = (context as? LoomUIContextProviding)?.loomUI else { return }
        self.environment = environment
        session.view = self
        let images = LeftSidebarImages(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let libraries = LeftSidebarSession.libraries(session, context: context)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "sidebar.folders", bundle: .module), environment: loom, account: context as AnyObject, frame: listFrame, state: ["m": .record(LoomRecord(["w": .double(Double(bounds.width)), "rows": .list([]), "lo": .int(0)]))], libraries: libraries, images: images, rendersInitially: false, hostTextRegistry: images.titles) else { return }
        screen.view.preferLayerBackedListRendering()
        screen.view.updateNow()
        self.screen = screen
        self.images = images
        addSubview(screen.view, positioned: .below, relativeTo: edit)
        registerForDraggedTypes(environment.folderDropTypes)
        folderDrop = environment.makeFolderDropTarget(view: screen.view, targets: { [weak self] in
            guard let self, let view = self.loomView else { return [] }
            return self.session.entries.map { entry in
                guard case let .folder(_, _, filter, unread, _) = entry else { preconditionFailure() }
                let id = String(entry.stableId)
                return (filter, "folder." + id, ["folder.icon." + id, unread > 0 && view.element(withId: "folder.badge." + id) != nil ? "folder.badge." + id : "", "folder.title." + id])
            }
        }, appearance: { [weak images] id, snapshots in
            images?.folderDropAppearance(id, snapshots: snapshots)
        }, selectionFrame: { [weak self] in
            guard let self, let view = self.loomView, let scroll = view.element(withId: "folders.list") else { return nil }
            var y = view.renderedFrame(scroll).minY - scroll.scrollOffset.y
            for row in self.record["rows"]?.asList ?? [] {
                guard case let .record(record) = row, let height = record["h"]?.asDouble else { continue }
                if record["selected"]?.isTruthy == true, let id = Int32(record["id"]?.text ?? "") {
                    return (id, view.convert(NSRect(x: 0, y: y, width: view.bounds.width, height: CGFloat(height)), to: nil))
                }
                y += CGFloat(height)
            }
            return nil
        })
        needsLayout = true
    }

    fileprivate func set(entries: [LeftSibarBarEntry], lo: Int, context: any AccountContextProtocol, animated: Bool) {
        session.entries = entries
        session.lo = lo
        guard let images, let environment else { return }
        let previousTitles = images.begin()
        let width = bounds.width
        var height: CGFloat = 0
        let rows: [Value] = entries.map { entry in
            let row = LeftSidebarLoom.row(entry, width: width, context: context, environment: environment, images: images)
            height += row.height
            return row.value
        }
        images.finish(previousTitles: previousTitles)
        contentHeight = height
        record = ["w": .double(Double(width)), "rows": .list(rows), "lo": .int(lo)]
        push(animated: animated)
        needsLayout = true
    }

    private func push(animated: Bool) {
        guard let screen, !record.isEmpty else { return }
        let value = Value.record(LoomRecord(record))
        guard value != pushed else { return }
        pushed = value
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        _ = screen.handle("update", [value])
        screen.view.updateNow()
        CATransaction.commit()
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        let theme = theme as! TelegramPresentationTheme
        edit.set(image: theme.icons.folders_sidebar_edit, for: .Normal)
        edit.borderColor = theme.colors.grayIcon.withAlphaComponent(0.1)
        needsLayout = true
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func rightMouseDown(with event: NSEvent) {
        super.rightMouseDown(with: event)
        let menu = ContextMenu()
        menu.addItem(ContextMenuItem(L.navigation.edit, handler: { [weak self] in
            if let environment = self?.environment {
                let context = environment.context
                context.bindings.rootNavigation().push(ChatListFiltersListController(context: context, environment: environment))
            }
        }, itemImage: environment?.menuImage(.menu_edit)))
        AppMenu.show(menu: menu, event: event, for: self)
    }

    public func setTopContentInset(_ inset: CGFloat, animated: Bool) {
        guard topContentInset != inset else { return }
        topContentInset = inset
        needsLayout = true
        guard animated, window?.isVisible == true, !inLiveResize,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = screen?.view.layer else { return }
        let previousTop = layer.presentation()?.frame.minY ?? layer.frame.minY
        layoutSubtreeIfNeeded()
        let offset = previousTop - layer.frame.minY
        guard offset != 0 else { return }
        let motion = CABasicAnimation(keyPath: "position.y")
        motion.fromValue = layer.position.y + offset
        motion.toValue = layer.position.y
        motion.duration = 0.2
        motion.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(motion, forKey: "folderTopInset")
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { folderDrop?.update(sender) ?? [] }
    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { folderDrop?.update(sender) ?? [] }
    public override func draggingExited(_ sender: NSDraggingInfo?) { folderDrop?.exit() }
    public override func draggingEnded(_ sender: NSDraggingInfo) { folderDrop?.exit() }
    public override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { !(folderDrop?.update(sender).isEmpty ?? true) }
    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { folderDrop?.perform(sender) ?? false }

    public override var isHidden: Bool {
        didSet { if isHidden { folderDrop?.exit() } }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { folderDrop?.exit() }
    }

    private var listFrame: NSRect {
        let footer = min(50, bounds.height)
        let top = min(topContentInset, bounds.height - footer)
        return NSMakeRect(0, top, bounds.width, bounds.height - footer - top)
    }

    public override func layout() {
        super.layout()
        let list = listFrame
        let footer = min(50, bounds.height)
        screen?.view.frame = list
        edit.frame = NSMakeRect(0, bounds.height - footer, bounds.width, footer)
        edit.border = list.height < contentHeight ? [.Top] : []
        if let width = record["w"]?.asDouble, CGFloat(width) != bounds.width, let context = environment?.context {
            set(entries: session.entries, lo: session.lo, context: context, animated: false)
        }
    }
}

enum LeftSibarBarEntry : Comparable, Identifiable {
    static func < (lhs: LeftSibarBarEntry, rhs: LeftSibarBarEntry) -> Bool {
        return lhs.index < rhs.index
    }
    case folder(index: Int, selected: Bool, filter: ChatListFilter, unreadCount: Int, hasUnmutedUnread: Bool)

    var stableId: Int32 {
        switch self {
        case let .folder(_, _, filter, _, _):
            return filter.sidebarId
        }
    }

    var index: Int {
        switch self {
        case let .folder(index, _, _, _, _):
            return index
        }
    }
}

func leftSidebarEntries(_ filterData: SidebarState, _ badges: ChatListFilterBadges) -> [LeftSibarBarEntry] {
    return leftSidebarEntries(filterData, badgeForFilter: { filter in
        badges.count(for: filter).map { ($0.count, $0.hasUnmutedUnread) }
    })
}

func leftSidebarEntries(_ filterData: SidebarState, badgeForFilter: (ChatListFilter) -> (count: Int, hasUnmutedUnread: Bool)?) -> [LeftSibarBarEntry] {
    filterData.tabs.enumerated().map { index, filter in
        let badge = badgeForFilter(filter)
        return .folder(index: index, selected: filter.sidebarId == filterData.selectedFilterId, filter: filter, unreadCount: badge?.count ?? 0, hasUnmutedUnread: badge?.hasUnmutedUnread ?? false)
    }
}

public final class LeftSidebarController: SidebarViewController<LeftSidebarView> {

    let filterData: Signal<SidebarState, NoError>
    private let badges: Signal<ChatListFilterBadges, NoError>

    private let disposable = MetaDisposable()

    public init(_ context: any AccountContextProtocol, environment: SidebarUIEnvironment, filterData: Signal<SidebarState, NoError>, badges: Signal<ChatListFilterBadges, NoError>) {
        self.filterData = filterData
        self.badges = badges
        super.init(context, environment: environment)
        self.bar = .init(height: 0)
        self.insets = LeftSidebarView.inset
    }

    deinit {
        disposable.dispose()
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        genericView.updateLocalizationAndTheme(theme: theme)
    }

    public override var backdorColor: NSColor {
        return .clear
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        let context = self.context
        let environment = self.environment

        genericView.install(context: context, environment: environment)
        let session = genericView.session
        session.select = { filter in
            environment.navigateToFilter(filter.sidebarId)
        }
        session.menuItems = { filter, unreadCount, allMuted in
            return filterContextMenuItems(filter, unreadCount: unreadCount, includeAllMuted: allMuted, context: context, environment: environment)
        }
        session.move = { from, to in
            _ = context.engine.peers.updateChatListFiltersInteractively({ filters in
                return sidebarReorderedFilters(filters, from: from, to: to, rangeLocation: 0, offset: 0)
            }).start()
        }

        genericView.edit.set(handler: { _ in
            if (context.bindings.rootNavigation().controller as? LoomScreenController)?.screenId == "settings.folders" {
                return
            }
            context.bindings.rootNavigation().push(ChatListFiltersListController(context: context, environment: environment))
        }, for: .Click)

        let signal = combineLatest(queue: .mainQueue(), filterData, badges, appearanceSignal) |> map { filterData, badges, _ in
            return leftSidebarEntries(filterData, badges)
        }

        var first = true
        disposable.set(signal.start(next: { [weak self] entries in
            guard let `self` = self else {
                return
            }
            let range = sidebarResortRange(rowCount: entries.count, isPremium: context.isPremium)
            self.genericView.set(entries: entries, lo: range.location, context: context, animated: !first)
            first = false
            self.genericView.updateLocalizationAndTheme(theme: theme)
            self.readyOnce()
        }))
    }
}
