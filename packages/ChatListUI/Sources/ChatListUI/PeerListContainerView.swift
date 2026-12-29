import ChatHistoryModel
import PlatformServices
import SwiftSignalKit
import ColorPalette
import Foundation; import FoundationUtils
import TelegramCore
import TelegramContext
import TelegramMedia
import TelegramTheme
import TelegramUtils
import InputDataUI
import Localization
import LoomCore
import LoomUI

struct PeerListActions {
    let context: any AccountContextProtocol
    let openStory:(StoryInitialIndex?, Bool, Bool)->Void
    let getStoryInterfaceState:()->StoryListChatListRowItem.InterfaceState
    let revealStoriesState:()->Void
    let setupFilter: (ChatListFilter)->Void
    let tabsMenuItems: (ChatListFilter, Int?, Bool?)->[ContextMenuItem]
    let getController:()->LoomScreenHost?
    let navigationBarLeftPosition:()->CGFloat
    let contextMenu:()->ChatListRowMenu
    let selectSearchTag:(PeerListState.SelectedSearchTag)->Void
    let setPeerAsTag:(EnginePeer?)->Void
}

public final class PeerListPane: LoomScreenLibrary {
    private weak var page: LoomScreenController?
    private let initialFrame: NSRect
    public var frame: NSRect { page?.bounds ?? initialFrame }
    private var bounds: NSRect { frame.size.bounds }
    private var backingScaleFactor: CGFloat { page?.window?.backingScaleFactor ?? System.backingScale }
    private var dragWidth: CGFloat = 0
    private var revision = 0
    private var search: [String: LoomHostedControl] = [:]
    private var lastMetrics: [Value] = []
    private var skinChanges: PlatformObservation?

    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.media = { [weak self] element, _ in
            guard let self else { return nil }
            switch element.style.image {
            case "header": return header.map { LoomHostedControl($0.view, opacity: true) }
            case "dock": return dockScreen.map { LoomHostedControl($0.view, opacity: true) }
            default: return search[element.style.image] ?? listOverlay
            }
        }
    }

    public func attach(_ screen: LoomScreenController) {
        page = screen
        screen.isEmbeddedPage = true
    }

    func presentSearch(_ slot: LoomHostedControl, animated: Bool) {
        revision += 1
        let key = "search.\(revision)"
        search[key] = slot
        page?.handle("showSearch", [.string(key), .bool(animated), LoomSkinHost.chatTokens])
    }

    func closeSearch(animated: Bool) {
        page?.handle("closeSearch", [.bool(animated)])
    }

    func releaseSearch(_ key: String) { search.removeValue(forKey: key) }

    var folderSidebarWindowControlsInset: CGFloat? {
        didSet { if oldValue != folderSidebarWindowControlsInset { updateLayout(frame.size) } }
    }

    var windowButtonsInset: CGFloat = 0 {
        didSet { if oldValue != windowButtonsInset { updateLayout(frame.size) } }
    }

    let shell = ChatListShell()
    private var panels: ChatListSlots { shell.panels }
    private var headingText = ""

    public var layoutBottomOverlay: ((CGFloat) -> NSRect?)?

    public var contentBottomInset: CGFloat = 0 {
        didSet { if contentBottomInset != oldValue { updateBottomControls(size: frame.size) } }
    }

    private var header: LoomEmbeddedScreen?
    private var environment: LoomUIEnvironment?
    private var configured: Value?
    private var presented: [String: Value] = [:]
    private lazy var menus = ChatListRowLoomMenu()
    private let title = ChatListHeaderTitle()
    private var downloads: DownloadsControl?
    private var visibleRemovalUndo: PendingChatRemovalToast?
    private var dockScreen: LoomEmbeddedScreen?
    private var forum: (peerId: EnginePeer.Id, caption: Value)?

    var scrolledAway: Bool = false {
        didSet {
            if oldValue != scrolledAway, let state {
                shell.configure(state, swiping: delta != nil, scrolledAway: scrolledAway)
                updateBottomControls(size: frame.size, move: "settle")
            }
        }
    }

    private var listFrame: NSRect = .zero
    private var listBottomInset: CGFloat = 0
    var forwardLoomListScroll: ((PlatformInputEvent) -> Bool)?
    var listOverlay: LoomHostedControl? {
        didSet {
            if let oldValue, let root = page?.loomView, oldValue.view.superview !== root,
               let key = root.value(of: "list")?.asString {
                root.releaseNativeControl(id: "list." + key)
                oldValue.view.layer?.opacity = 1
            }
            revision += 1
            page?.set("list", .string(listOverlay == nil ? "" : "rows.\(revision)"))
            updateMetrics()
        }
    }

    private lazy var forwardListScroll: (PlatformInputEvent) -> Void = { [weak self] event in
        _ = self?.forwardLoomListScroll?(event)
    }

    func updateFolderPagingPosition(_ position: CGFloat, animated: Bool) {
        loomFolders?.updatePagingPosition(position, animated: animated)
    }

    public let searchView: ChatListSearchField

    private var onTitle: (() -> Void)?
    func onTitleClick(_ action: @escaping () -> Void) { onTitle = action }

    private var viewport: ChatListSlots {
        shell.viewport(frame.size, sidebar: folderSidebarWindowControlsInset ?? 0, stories: storiesItem?.navigationHeight ?? 0)
    }

    public var searchViewRect: NSRect { viewport.rect("search") }

    private var layoutSize: NSSize?

    private func updateHeading() {
        headingText = shell.title(forum: state?.forumPeer?.peer.title)
    }

    init(frame frameRect: NSRect = .zero) {
        initialFrame = frameRect
        searchView = ChatListSearchField(frame: NSMakeRect(10, 0, 0, 0))
        skinChanges = NotificationCenter.default.observe(Self.skinNotifications) { [weak self] in self?.skinDidChange() }
        searchView.externalScroll = forwardListScroll

        updateLayout(frame.size)
    }

    private var state: PeerListState?
    private var arguments: PeerListActions?

    private var storiesItem: StoryListChatListRowItem?
    private(set) var storiesStrip: ChatListStoriesStrip?

    private var loomFolders: ChatListLoomFolders?

    public var openProxy: (() -> Void)?
    public var openCurrentProfile:((EnginePeer.Id)->Void)? = nil
    public var openStatus: ((LoomView, String) -> Void)?

    private static var skinNotifications: [Notification.Name] {
        #if DEBUG
        return [LoomSkinHost.changed, ChatListShell.documentChanged]
        #else
        return [LoomSkinHost.changed]
        #endif
    }

    private func skinDidChange() {
        page?.handle("skinChanged", [LoomSkinHost.chatTokens, .bool(LoomSkinHost.presents("contacts.list"))])
        if let environment { searchView.attach(environment) }
        guard let state, let arguments else { return }
        updateState(state, arguments: arguments, animated: false)
    }

    private func makeHeader(_ context: any AccountContextProtocol) -> LoomEmbeddedScreen? {
        if let header { return header }
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "chatlist.header", bundle: .module), environment: environment, account: context,
                                              frame: bounds, media: { [weak self] element, _ in self?.slot(element.style.image) },
                                              layers: { [weak self] element in self?.title.hostedLayer(for: element) },
                                              rendersInitially: false) else { return nil }
        screen.view.passesThroughUnpainted = true
        screen.view.pausesWhenInactive = true
        screen.view.claimsUnhandledHit = { [weak self, weak screen] point in
            guard let pane = self?.page?.loomView, let view = screen?.view,
                  let region = pane.frame(ofElement: "drag-region") else { return false }
            return view.handlerWindow?.claimsDrag(view, at: point, within: view.convert(region, from: pane)) == true
        }
        title.statusPlacement = { [weak screen] in
            guard let view = screen?.view, let window = view.hostWindow, let frame = view.frame(ofElement: "header-status") else { return nil }
            return (window, view.convert(frame, to: nil))
        }
        screen.externalScroll = { [forwardListScroll] event in
            forwardListScroll(event)
            return true
        }
        screen.onEvent = { [weak self] event, arguments in self?.handle(event, arguments) }
        header = screen
        page?.set("header", .bool(true))
        self.environment = environment
        searchView.attach(environment)
        return screen
    }

    private func slot(_ name: String) -> LoomNativeControl? {
        switch name {
        case "chatlist.header.search":
            return LoomHostedControl(searchView.searchView, opacity: true) { [weak searchView] element in
                let value = element.style.value
                searchView?.searchView.isHidden = value == 0
                searchView?.embeddedInPill = value == 2
                searchView?.place(value)
            }
        case "chatlist.header.stories":
            return storiesStrip.map { LoomHostedControl($0.view, opacity: true, keepsSize: true) }
        case "chatlist.header.folders":
            return loomFolders?.screen.map { LoomHostedControl($0.view, opacity: true) }
        default:
            return nil
        }
    }

    private func handle(_ event: String, _ values: [Value]) {
        switch (event, values.first?.asString) {
        case ("activate", "scrollUp"):
            arguments?.getController()?.scrollup()
        case ("activate", "back"):
            arguments?.getController()?.navigationController?.back()
            searchView.cancel(true)
        case ("activate", "railSearch"):
            guard let owner = arguments?.getController(), let navigation = owner.navigationController else { return }
            if navigation.controller !== owner { navigation.back() }
            owner.focusSearch(animated: true)
        case ("activate", "skin"):
            if let context = arguments?.context { LoomSkinHost.slot?("chatList.leading", context) }
        case ("activate", "apps"):
            if let context = arguments?.context { AppActions.perform(.featureBringMiniAppsToFront, context) }
        case ("activate", "lock"):
            header?.view.handlerWindow?.perform(shortcut: "lock_passcode")
        case ("activate", "proxy"):
            openProxy?()
        case let ("menu", kind?):
            showMenu(anchor: "header-" + kind)
        case ("title", _):
            onTitle?()
        case ("profile", _):
            if let forum { openCurrentProfile?(forum.peerId) }
        case ("status", _):
            if let view = header?.view, view.frame(ofElement: "header-status") != nil { openStatus?(view, "header-status") }
        case ("composeMenuSelection", _):
            if let id = values.first { menus.pick(id) }
        default:
            break
        }
    }

    public func showComposeMenu() {
        showMenu(anchor: "header-search")
    }

    private func showMenu(anchor id: String) {
        guard let header, let menu = arguments?.contextMenu(), let anchor = header.view.popoverAnchor(id: id), let window = anchor.window else { return }
        let current = header.view.menuInput ?? Platform.current.input.currentEvent
        let isClick = current.map { $0.hostWindow === window && [.mouseDown, .mouseUp, .rightMouseDown, .rightMouseUp].contains($0.kind) } ?? false
        guard let event = isClick ? current : anchor.centeredMenuEvent() else { return }
        var options = LoomMenuOptions(event: event, anchor: anchor)
        options.style = LoomMenuDocument.style(PresentationTheme.current.colors)
        menus.present(menu, in: header.view, options: options) { record in
            _ = header.handle("composeMenu", [record])
        }
    }

    func updateState(_ state: PeerListState, arguments: PeerListActions, animated: Bool) {
        let previous = self.state
        let animated = animated && previous?.splitState == state.splitState
        let resized = previous?.splitState != state.splitState || previous?.appear != state.appear
        self.state = state
        self.arguments = arguments
        shell.configure(state, swiping: delta != nil, scrolledAway: scrolledAway)
        if previous?.mode != state.mode || previous?.isContacts != state.isContacts || previous?.forumPeer?.peer.title != state.forumPeer?.peer.title {
            updateHeading()
        }
        storiesItem = panels["hasStories"] ? state.stories.map {
            .init(context: arguments.context, isArchive: panels["archive"], state: $0, showsAddStory: panels["addStory"], open: arguments.openStory, getInterfaceState: arguments.getStoryInterfaceState, reveal: arguments.revealStoriesState)
        } : nil
        let foldersItem = !panels["folders"] ? nil : ChatListRevealItem(context: arguments.context, tabs: state.filterData.tabs, selected: state.filterData.filter, counters: state.filterData.badges, action: arguments.setupFilter, menuItems: arguments.tabsMenuItems, getCurrentStoriesState: { [weak self] in
            self?.arguments?.getStoryInterfaceState()
        })

        if panels["forumTitle"], let forumData = state.forumPeer {
            forum = (forumData.peer.id, .record(["title": .string(forumData.peer.displayTitle),
                                                 "status": .string(stringStatus(peer: .channel(forumData.peer), memberCount: forumData.memberCount, timeDifference: arguments.context.timeDifference).status),
                                                 "controlsInset": .double(Double(Hosts.current.controlsInset))]))
        } else {
            forum = nil
        }

        if let item = self.storiesItem {
            if self.storiesStrip == nil, let current = ChatListStoriesStrip(frame: NSMakeRect(0, 50, frame.width, item.height), context: arguments.context) {
                self.storiesStrip = current
            }
            self.storiesStrip?.set(item: item, animated: animated)
        } else {
            self.storiesStrip = nil
        }

        if let item = foldersItem {
            let current = loomFolders ?? ChatListLoomFolders()
            if loomFolders == nil {
                current.forwardListScroll = forwardListScroll
                self.loomFolders = current
            }
            current.set(item: item)
        } else {
            self.loomFolders = nil
        }

        title.updateStatus(panels["premium"] ? state.peer : nil, context: arguments.context, animated: animated)

        if resized { delta = nil }
        updateLayout(frame.size, move: !animated ? "" : previous?.appear != state.appear ? "appear" : "settle")
    }

    func appearanceChanged() {
        if state != nil { updateHeading() }
        searchView.refreshSearchStyle()
        if let environment { searchView.attach(environment) }
        updateLayout(frame.size)
    }

    public private(set) var delta: CGFloat? = nil

    public func updateSwipingState(_ state: LoomSwipeTracker, controller: LoomScreenHost) -> Void {
        let keep = controller.stake.keepLeft
        let (phase, value, move) = switch state.phase {
        case .changed: ("swiping", state.distance, "")
        case .began: ("start", CGFloat(0), "")
        case .committed: ("success", CGFloat(0), "settle")
        case .cancelled: ("failed", CGFloat(0), "settle")
        }
        delta = shell.decide("swipe", .string(phase), .double(value), .double(frame.width), .double(keep)).asFiniteDouble.map { CGFloat($0) }
        if let arguments = arguments, let state = self.state {
            self.updateState(state, arguments: arguments, animated: !move.isEmpty)
        }

        self.updateLayout(frame.size, move: move)
    }

    private func present(_ fields: [String: Value], in header: LoomEmbeddedScreen) {
        let changed = fields.filter { presented[$0.key] != $0.value }
        guard !changed.isEmpty else { return }
        for (key, value) in changed {
            presented[key] = value
            header.view.set(key, value)
        }
        header.view.updateNow()
    }

    public func updateLayout(_ size: NSSize, move: String = "") {
        guard let state, let arguments, let header = makeHeader(arguments.context), let input = shell.configuration else { return }
        let move = layoutSize == size ? move : ""
        layoutSize = size
        if configured != input {
            configured = input
            _ = header.handle("configure", [input])
        }
        let leftPosition = arguments.getController()?.navigationController?.navigationBarLeftPosition ?? windowButtonsInset
        dragWidth = shell.arrange(width: size.width, buttons: windowButtonsInset, sidebar: folderSidebarWindowControlsInset ?? 0,
                                  header: leftPosition, scale: backingScaleFactor).number("width")
        if let badge = title.badge, badge.visibilityView !== header.view { badge.visibilityView = header.view }
        let connecting = switch state.connectionStatus {
        case .connecting, .waitingForNetwork: true
        case .online, .updating: false
        }
        let stories: Value = storiesItem.map { item in
            .record(["shown": .bool(true), "count": .int(item.compactItemsCount), "progress": .double(Double(item.progress)),
                     "height": .double(Double(item.height)), "offset": .double(Double(item.navigationHeight))])
        } ?? .record(["shown": .bool(false), "count": .int(-1), "progress": .double(1), "height": .double(0), "offset": .double(0)])
        present([
            "move": .string(move),
            "metrics": .record(["width": .double(Double(size.width)), "height": .double(Double(size.height)), "buttons": .double(Double(windowButtonsInset)),
                                "sidebar": .double(Double(folderSidebarWindowControlsInset ?? 0)), "header": .double(Double(leftPosition)),
                                "left": .double(Double(folderSidebarWindowControlsInset ?? arguments.navigationBarLeftPosition())),
                                "scale": .double(Double(backingScaleFactor))]),
            "stories": stories, "title": title.facts(headingText), "swipe": .double(Double(getDeltaProgress() ?? -1)),
            "forum": forum?.caption ?? .record(["title": .string(""), "status": .string(""), "controlsInset": .double(0)]),
            "facts": .record(["connecting": .bool(connecting), "proxy": .bool(state.proxySettings.enabled), "retina": .bool(backingScaleFactor == 2),
                              "forum": .bool(forum != nil), "folders": .bool(loomFolders?.screen != nil), "passcode": .bool(state.hasPasscode)])
        ], in: header)
        if let item = storiesItem, let strip = storiesStrip {
            strip.set(item: item, size: NSMakeSize(size.width, item.height), animated: !move.isEmpty)
        }
        if let folders = loomFolders, let item = folders.item {
            folders.set(item: item)
        }
        updateBottomControls(size: size, move: move)
        updateScrollerInset(animated: !move.isEmpty)
    }

    private func getDeltaProgress() -> CGFloat? {
        shell.swipeProgress(delta, width: frame.width, short: state?.appear == .short)
    }

    public var navigationHeight: CGFloat { viewport.number("navigation") }

    public var statusHeight: CGFloat { panels.number("status") }

    public func updateScrollerInset(animated: Bool) {
        if listOverlay != nil { onListInsets?(navigationHeight, listBottomInset, animated) }
        updateMetrics()
    }

    var onListInsets: ((_ top: CGFloat, _ bottom: CGFloat, _ animated: Bool) -> Void)?

    private func updateMetrics() {
        let metrics: [Value] = [.double(Double(navigationHeight)), .double(Double(listFrame.height)), .double(Double(dragWidth)),
                                .double(Double(statusHeight)), .double(Double(searchViewRect.minY))]
        guard metrics != lastMetrics, let page else { return }
        lastMetrics = metrics
        page.handle("metrics", metrics)
    }

    public func updateBottomControls(size: NSSize, move: String = "") {
        let dock = dockFrames(size)
        updateDock(dock, size: size, move: move)
        let top = dock.number("top")
        let overlay = layoutBottomOverlay?(top)
        let layout = shell.bottom(size, top: top, overlay: overlay, stacked: dock["stacked"], inset: contentBottomInset)
        if let header, presented["bottom"] != layout.value {
            present(["bottom": layout.value, "dockMove": .string(move)], in: header)
        }
        listFrame = NSMakeRect(0, 0, size.width, layout.number("height"))
        updateMetrics()
        let bottomInset = layout.number("inset")
        if listBottomInset != bottomInset {
            listBottomInset = bottomInset
            updateScrollerInset(animated: false)
        }
    }

    private func dockFrames(_ size: CGSize) -> ChatListSlots {
        shell.dock(size, inset: contentBottomInset, downloads: pendingDownloads?.state.isEmpty == false, undo: pendingRemovalUndo != nil)
    }

    private var pendingRemovalUndo: (toast: PendingChatRemovalToast, context: any AccountContextProtocol, window: ObjectIdentifier, undo: () -> Void)?
    private var pendingDownloads: (state: DownloadsSummary.State, context: any AccountContextProtocol, open: () -> Void)?
    private var downloadsChanged = false
    private var closeRemovalNotice: (() -> Void)?
    private static var removalPanes: [() -> PeerListPane?] = []
    private var matchingPanes: [PeerListPane] {
        guard let pending = pendingRemovalUndo else { return [] }
        return Self.removalPanes.compactMap { $0() }.filter {
            $0.pendingRemovalUndo?.window == pending.window && $0.pendingRemovalUndo?.context.account.id == pending.context.account.id
        }
    }
    private var undoChanged = false

    private var inSight: Bool { page?.loomView?.hostWindow != nil }

    func cameIntoSight() { matchingPanes.forEach { $0.dismissRemovalNotice() } }
    private func dismissRemovalNotice() { closeRemovalNotice?(); closeRemovalNotice = nil }

    public func updateRemovalUndo(_ toast: PendingChatRemovalToast?, context: any AccountContextProtocol, undo: @escaping () -> Void, animated: Bool) {
        dismissRemovalNotice()
        Self.removalPanes.removeAll { $0() == nil || $0() === self }
        let window = context.window
        pendingRemovalUndo = toast.map { ($0, context, ObjectIdentifier(window), undo) }
        if toast != nil { Self.removalPanes.append { [weak self] in self } }
        undoChanged = true
        if inSight { cameIntoSight() }
        Queue.mainQueue().justDispatch { [weak self] in
            guard let self, let toast, self.pendingRemovalUndo?.toast == toast, !self.matchingPanes.contains(where: { $0.inSight || $0.closeRemovalNotice != nil }) else { return }
            self.closeRemovalNotice = LoomAppUI.toast(toast.text, button: translate(key: "Chat.UndoManager.Undo", []), seconds: toast.duration, for: window) { _ in undo() }
        }
        updateBottomControls(size: frame.size, move: animated ? "dock" : "")
    }

    public func updateDownloads(_ state: DownloadsSummary.State, context: any AccountContextProtocol, open: @escaping () -> Void, animated: Bool) {
        pendingDownloads = (state, context, open)
        downloadsChanged = true
        updateBottomControls(size: frame.size, move: animated ? "dock" : "")
    }

    private func updateDock(_ dock: ChatListSlots, size: NSSize, move: String) {
        if dockScreen == nil, dock["stacked"], let context = pendingDownloads?.context ?? pendingRemovalUndo?.context,
           let environment = (context as? LoomUIContextProviding)?.loomUI,
           let screen = LoomEmbeddedScreen(.bundled(id: "chatlist.dock", bundle: .module), environment: environment,
                                           account: context, frame: size.bounds) {
            dockScreen = screen
            screen.view.passesThroughUnpainted = true
            screen.onEvent = { [weak self] event, arguments in
                switch event {
                case "undo": self?.pendingRemovalUndo?.undo()
                case "open": self?.pendingDownloads?.open()
                case "markSeen":
                    if let pending = self?.pendingDownloads {
                        self?.downloads?.markSeen(context: pending.context, wait: arguments.first?.asDouble)
                    }
                case "countdownClock": self?.dockScreen?.handle("tick", [.double(PlatformClock.now)])
                default: break
                }
            }
            page?.set("dock", .bool(true))
        }
        guard let screen = dockScreen else { return }
        guard downloadsChanged || undoChanged || screen.view.value(of: "dock") != dock.value || screen.view.frame.size != size else { return }
        if dock["showDownloads"], let pending = pendingDownloads {
            if downloads == nil || downloadsChanged {
                let source = downloads ?? DownloadsControl()
                downloads = source
                source.update(pending.state, context: pending.context, screen: screen, animated: !move.isEmpty)
            }
        } else {
            downloads = nil
        }
        let toast = dock["showUndo"] ? pendingRemovalUndo?.toast : nil
        if toast != visibleRemovalUndo {
            visibleRemovalUndo = toast
            if let toast {
                let accent = darkAppearance.colors.accent.loomSRGBHex(uppercase: false)
                screen.view.dispatch("toast", [
                    .string(toast.text), .string(accent), .double(toast.deadline), .double(toast.duration), .double(PlatformClock.now)
                ])
            }
        }
        downloadsChanged = false
        undoChanged = false
        screen.view.performPresentationUpdate {
            screen.handle("place", [dock.value, .string(move)])
        }
    }
}
