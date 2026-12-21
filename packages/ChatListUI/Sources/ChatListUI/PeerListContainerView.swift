import ChatHistoryModel
import Cocoa
import ColorPalette
import LoomAppKit; import FoundationUtils
import Postbox
import TelegramCore
import TelegramContext
import TelegramMedia
import TelegramTheme
import TelegramUtils
import InputDataUI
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
    let setPeerAsTag:(Peer?)->Void
}

final class ChatListHeaderSlot: LoomNativeControl {
    let view: NSView
    private let apply: ((Double) -> Void)?
    private let keepsSize: Bool
    let followsAncestorMotion: Bool

    init(_ view: NSView, followsAncestorMotion: Bool = false, keepsSize: Bool = false, apply: ((Double) -> Void)? = nil) {
        self.view = view
        self.followsAncestorMotion = followsAncestorMotion
        self.keepsSize = keepsSize
        self.apply = apply
    }

    func frame(for rect: CGRect) -> CGRect {
        keepsSize ? CGRect(origin: rect.origin, size: view.frame.size) : rect
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        apply?(element.style.value)
    }

    var followsAncestorOpacity: Bool { true }
}

public final class PeerListPane: NSObject {
    private weak var page: LoomScreenController?
    private let initialFrame: NSRect
    public var frame: NSRect { page?.bounds ?? initialFrame }
    private var bounds: NSRect { frame.size.bounds }
    private var backingScaleFactor: CGFloat { page?.window?.backingScaleFactor ?? System.backingScale }
    private var dragWidth: CGFloat = 0
    private var revision = 0
    private var search: [String: ChatListHeaderSlot] = [:]
    private var lastMetrics: [Value] = []

    func makePage(context: (any AccountContextProtocol)?, contacts: Bool, navigation: Value) -> LoomScreenController? {
        let environment = (context as? LoomUIContextProviding)?.loomUI ?? LoomUIEnvironment {
            LoomUIContext(theme: .light, localize: { $0 })
        }
        let media: LoomNativeControlFactory = { [weak self] element, _ in
            guard let self else { return nil }
            switch element.style.image {
            case "header": return self.header.map { ChatListHeaderSlot($0.view) }
            case "dock": return self.dockScreen.map { ChatListHeaderSlot($0.view) }
            default: return self.search[element.style.image] ?? self.listOverlay
            }
        }
        guard let screen = LoomScreens.make(.bundled(id: "chatlist.pane", bundle: .module), environment: environment, account: context,
                                            state: ["contacts": .bool(contacts), "navigation": navigation], media: media) as? LoomScreenController else { return nil }
        page = screen
        screen.isEmbeddedPage = true
        _ = screen.hostObject("chatlist.slots") { self }
        return screen
    }

    func presentSearch(_ slot: ChatListHeaderSlot, animated: Bool) {
        revision += 1
        let key = "search.\(revision)"
        search[key] = slot
        page?.handle("showSearch", [.string(key), .bool(animated), LoomSkinHost.chat?.tokens ?? .record(LoomRecord())])
    }

    func closeSearch(animated: Bool) {
        page?.handle("closeSearch", [.bool(animated)])
    }

    func releaseSearch(_ key: String) {
        search.removeValue(forKey: key)
    }


    var folderSidebarWindowControlsInset: CGFloat? {
        didSet {
            if oldValue != folderSidebarWindowControlsInset {
                updateLayout(frame.size, transition: .immediate)
            }
        }
    }

    var windowButtonsInset: CGFloat = 0 {
        didSet {
            if oldValue != windowButtonsInset {
                updateLayout(frame.size, transition: .immediate)
            }
        }
    }

    let shell = ChatListShell()
    private var panels: ChatListSlots { shell.panels }
    private var headingText = ""

    public var layoutBottomOverlay: ((CGFloat, ContainedViewLayoutTransition) -> NSRect?)?

    public var contentBottomInset: CGFloat = 0 {
        didSet {
            guard contentBottomInset != oldValue else {
                return
            }
            updateBottomControls(size: frame.size, transition: .immediate)
        }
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
    private var forum: (peerId: PeerId, caption: Value)?

    var scrolledAway: Bool = false {
        didSet {
            if oldValue != scrolledAway, let state {
                shell.configure(state, swiping: delta != nil, scrolledAway: scrolledAway)
                updateBottomControls(size: frame.size, transition: .animated(duration: 0.2, curve: .easeOut))
            }
        }
    }

    private var listFrame: NSRect = .zero
    private var listBottomInset: CGFloat = 0
    var forwardLoomListScroll: ((NSEvent) -> Bool)?
    var listOverlay: ChatListHeaderSlot? {
        didSet {
            if let oldValue, let root = page?.loomView, oldValue.view.superview !== root,
               let key = root.runtime.value(of: "list")?.asString {
                root.releaseNativeControl(id: "list." + key)
            }
            revision += 1
            page?.set("list", .string(listOverlay == nil ? "" : "rows.\(revision)"))
            updateMetrics()
        }
    }

    private func forwardListScroll(_ event: NSEvent) {
        _ = forwardLoomListScroll?(event)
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
        searchView = ChatListSearchField(frame: NSMakeRect(10, 0, 0, 0), searchTheme: Self.searchTheme(theme), imageScale: theme.scaleFactor)
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(skinDidChange), name: LoomSkinHost.changed, object: nil)
        #if DEBUG
        NotificationCenter.default.addObserver(self, selector: #selector(skinDidChange), name: ChatListShell.documentChanged, object: nil)
        #endif
        searchView.externalScroll = { [weak self] event in
            self?.forwardListScroll(event)
        }

        applyTheme()
    }

    private var state: PeerListState?
    private var arguments: PeerListActions?

    private var storiesItem: StoryListChatListRowItem?
    private(set) var storiesStrip: ChatListStoriesStrip?

    private var loomFolders: ChatListLoomFolders?

    public var openProxy: (() -> Void)?
    public var openCurrentProfile:((PeerId)->Void)? = nil
    public var openStatus: ((LoomView, String) -> Void)?

    @objc private func skinDidChange() {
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
                                              rendersInitially: false, hostTextRegistry: title.registry) else { return nil }
        screen.view.passesThroughUnpainted = true
        screen.view.claimsUnhandledHit = { [weak self, weak screen] point in
            guard let pane = self?.page?.loomView, let view = screen?.view, let window = view.window as? Window,
                  let region = pane.element(id: "drag-region") else { return false }
            return window.claimWindowDragHit(for: view, atLocal: point, within: view.convert(pane.rect(of: region), from: pane))
        }
        title.statusPlacement = { [weak screen] in
            guard let view = screen?.view, let window = view.window as? Window, let element = view.element(id: "header-status") else { return nil }
            return (window, view.convert(view.rect(of: element), to: nil))
        }
        screen.externalScroll = { [weak self] event in
            self?.forwardListScroll(event)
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
            return ChatListHeaderSlot(searchView.searchView) { [weak searchView] value in
                searchView?.searchView.isHidden = value == 0
                searchView?.embeddedInPill = value == 2
                searchView?.place(value)
            }
        case "chatlist.header.stories":
            return storiesStrip.map { ChatListHeaderSlot($0.view, keepsSize: true) }
        case "chatlist.header.folders":
            return loomFolders?.screen.map { ChatListHeaderSlot($0.view) }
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
        case ("activate", "proxy"):
            openProxy?()
        case let ("menu", kind?):
            showMenu(anchor: "header-" + kind)
        case ("title", _):
            onTitle?()
        case ("profile", _):
            if let forum { openCurrentProfile?(forum.peerId) }
        case ("status", _):
            if let view = header?.view, view.element(id: "header-status") != nil { openStatus?(view, "header-status") }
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
        let event: NSEvent
        if let current = header.view.menuEvent ?? Platform.current.input.nativeEvent, current.window === window,
           current.type == .leftMouseDown || current.type == .leftMouseUp || current.type == .rightMouseDown || current.type == .rightMouseUp {
            event = current
        } else {
            let center = anchor.convert(CGPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: nil)
            guard let synthetic = NSEvent.mouseEvent(with: .leftMouseDown, location: center, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            event = synthetic
        }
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
        if let environment, searchView.awaitsSkin { searchView.attach(environment) }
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
                                                 "status": .string(stringStatus(for: forumData.peerView, context: arguments.context).status),
                                                 "controlsInset": .double(Double(Window.controlsInset))]))
        } else {
            forum = nil
        }

        if let item = self.storiesItem {
            if self.storiesStrip == nil, let current = ChatListStoriesStrip(frame: NSMakeRect(0, 50, frame.width, item.height), context: arguments.context) {
                self.storiesStrip = current
                current.forwardVerticalScroll = { [weak self] event in
                    self?.forwardListScroll(event)
                }
            }
            self.storiesStrip?.set(item: item, animated: animated)
        } else {
            self.storiesStrip = nil
        }

        if let item = foldersItem {
            let current = loomFolders ?? ChatListLoomFolders()
            if loomFolders == nil {
                current.forwardListScroll = { [weak self] event in
                    self?.forwardListScroll(event)
                }
                self.loomFolders = current
            }
            current.set(item: item)
        } else {
            self.loomFolders = nil
        }

        title.updateStatus(panels["premium"] ? state.peer?.peer : nil, context: arguments.context, animated: animated)

        if resized { delta = nil }
        let transition: ContainedViewLayoutTransition = !animated ? .immediate :
            previous?.appear != state.appear ? .animated(duration: 0.4, curve: .spring) : .animated(duration: 0.2, curve: .easeOut)
        updateLayout(frame.size, transition: transition)
    }

    private static func searchTheme(_ theme: TelegramPresentationTheme) -> SearchTheme {
        SearchTheme(theme.colors.background, theme.search.searchImage, theme.search.clearImage, {
            L.chatList.searchPlaceholder
        }, theme.search.textColor, theme.search.placeholderColor)
    }

    public func updateLocalizationAndTheme(theme: PresentationTheme) {
        let theme = theme as! TelegramPresentationTheme
        if state != nil { updateHeading() }
        searchView.searchImageScale = theme.scaleFactor
        searchView.searchTheme = Self.searchTheme(theme)
        if let environment { searchView.attach(environment) }
        applyTheme()
    }

    private func applyTheme() {
        updateLayout(frame.size, transition: .immediate)
    }

    public private(set) var delta: CGFloat? = nil

    public func updateSwipingState(_ state: LoomSwipeTracker, controller: LoomScreenHost) -> Void {
        let keep = controller.stake.keepLeft
        let (phase, value, transition): (String, CGFloat, ContainedViewLayoutTransition) = switch state.phase {
        case .changed: ("swiping", state.distance, .immediate)
        case .began: ("start", 0, .immediate)
        case .committed: ("success", 0, .animated(duration: 0.2, curve: .easeOut))
        case .cancelled: ("failed", 0, .animated(duration: 0.2, curve: .easeOut))
        }
        delta = shell.decide("swipe", .string(phase), .double(value), .double(frame.width), .double(keep)).asFiniteDouble.map { CGFloat($0) }
        if let arguments = arguments, let state = self.state {
            self.updateState(state, arguments: arguments, animated: transition.isAnimated)
        }

        self.updateLayout(frame.size, transition: transition)
    }

    private func motion(_ transition: ContainedViewLayoutTransition) -> (duration: Double, curve: String) {
        guard case let .animated(duration, curve) = transition else { return (0, "easeOut") }
        return (duration, curve.loomMotionCurve)
    }

    private func present(_ fields: [String: Value], in header: LoomEmbeddedScreen) {
        let changed = fields.filter { presented[$0.key] != $0.value }
        guard !changed.isEmpty else { return }
        for (key, value) in changed {
            presented[key] = value
            header.view.runtime.set(key, value)
        }
        header.view.updateNow()
    }

    public func updateLayout(_ size: NSSize, transition: ContainedViewLayoutTransition) {
        guard let state, let arguments, let header = makeHeader(arguments.context), let input = shell.configuration else { return }
        let transition: ContainedViewLayoutTransition = layoutSize == size ? transition : .immediate
        layoutSize = size
        if configured != input {
            configured = input
            _ = header.handle("configure", [input])
        }
        let leftPosition = arguments.getController()?.navigationController?.navigationBarLeftPosition ?? windowButtonsInset
        let frames = shell.arrange(width: size.width, buttons: windowButtonsInset, sidebar: folderSidebarWindowControlsInset ?? 0,
                                   header: leftPosition, scale: backingScaleFactor)
        dragWidth = frames.number("width")
        let caption = title.caption(headingText, maxWidth: frames.number("maxTitle"), contacts: panels["contacts"], palette: header.view.theme)
        if let badge = title.badge, badge.visibilityView !== header.view { badge.visibilityView = header.view }
        let (duration, curve) = motion(transition)
        let connecting = switch state.connectionStatus {
        case .connecting, .waitingForNetwork: true
        case .online, .updating: false
        }
        let stories: Value = storiesItem.map { item in
            .record(["shown": .bool(true), "count": .int(item.compactItemsCount), "progress": .double(Double(item.progress)),
                     "height": .double(Double(item.height)), "offset": .double(Double(item.navigationHeight))])
        } ?? .record(["shown": .bool(false), "count": .int(-1), "progress": .double(1), "height": .double(0), "offset": .double(0)])
        present([
            "motion": .double(duration), "curve": .string(curve),
            "metrics": .record(["width": .double(Double(size.width)), "height": .double(Double(size.height)), "buttons": .double(Double(windowButtonsInset)),
                                "sidebar": .double(Double(folderSidebarWindowControlsInset ?? 0)), "header": .double(Double(leftPosition)),
                                "left": .double(Double(folderSidebarWindowControlsInset ?? arguments.navigationBarLeftPosition())),
                                "scale": .double(Double(backingScaleFactor))]),
            "stories": stories, "title": caption, "swipe": .double(Double(getDeltaProgress() ?? -1)),
            "forum": forum?.caption ?? .record(["title": .string(""), "status": .string(""), "controlsInset": .double(0)]),
            "facts": .record(["connecting": .bool(connecting), "proxy": .bool(state.proxySettings.enabled), "retina": .bool(backingScaleFactor == 2),
                              "forum": .bool(forum != nil), "folders": .bool(loomFolders?.screen != nil)])
        ], in: header)
        if let item = storiesItem, let strip = storiesStrip {
            strip.set(item: item, size: NSMakeSize(size.width, item.height), animated: transition.isAnimated)
        }
        if let folders = loomFolders, let item = folders.item {
            folders.set(item: item)
        }
        updateBottomControls(size: size, transition: transition)
        updateScrollerInset(animated: transition.isAnimated)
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

    public func updateBottomControls(size: NSSize, transition: ContainedViewLayoutTransition) {
        let dock = dockFrames(size)
        updateDock(dock, size: size, transition: transition)
        let top = dock.number("top")
        let overlay = layoutBottomOverlay?(top, transition)
        let layout = shell.bottom(size, top: top, overlay: overlay, stacked: dock["stacked"], inset: contentBottomInset)
        if let header, presented["bottom"] != layout.value {
            let (duration, curve) = motion(transition)
            present(["bottom": layout.value, "dockDuration": .double(duration), "dockCurve": .string(curve)], in: header)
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

    private var pendingRemovalUndo: (toast: PendingChatRemovalToast, context: any AccountContextProtocol, undo: () -> Void)?
    private var pendingDownloads: (state: DownloadsSummary.State, context: any AccountContextProtocol, open: () -> Void)?
    private var downloadsChanged = false
    private var undoChanged = false

    public func updateRemovalUndo(_ toast: PendingChatRemovalToast?, context: any AccountContextProtocol, undo: @escaping () -> Void, animated: Bool) {
        pendingRemovalUndo = toast.map { ($0, context, undo) }
        undoChanged = true
        updateBottomControls(size: frame.size, transition: animated ? .animated(duration: 0.2, curve: .easeInEaseOut) : .immediate)
    }

    public func updateDownloads(_ state: DownloadsSummary.State, context: any AccountContextProtocol, open: @escaping () -> Void, animated: Bool) {
        pendingDownloads = (state, context, open)
        downloadsChanged = true
        updateBottomControls(size: frame.size, transition: animated ? .animated(duration: 0.2, curve: .easeInEaseOut) : .immediate)
    }

    private func updateDock(_ dock: ChatListSlots, size: NSSize, transition: ContainedViewLayoutTransition) {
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
                case "countdownClock": self?.dockScreen?.handle("tick", [.double(CACurrentMediaTime())])
                default: break
                }
            }
            page?.set("dock", .bool(true))
        }
        guard let screen = dockScreen else { return }
        let runtime = screen.view.runtime
        guard downloadsChanged || undoChanged || runtime.value(of: "dock") != dock.value || screen.view.frame.size != size else { return }
        if dock["showDownloads"], let pending = pendingDownloads {
            if downloads == nil || downloadsChanged {
                let source = downloads ?? DownloadsControl()
                downloads = source
                source.update(pending.state, context: pending.context, screen: screen, animated: transition.isAnimated)
            }
        } else {
            downloads = nil
        }
        let toast = dock["showUndo"] ? pendingRemovalUndo?.toast : nil
        if toast != visibleRemovalUndo {
            visibleRemovalUndo = toast
            if let toast {
                let accent = TelegramThemeHooks.shared.darkAppearance().colors.accent.loomSRGBHex(uppercase: false)
                runtime.handle("toast", [
                    .string(toast.text), .string(accent), .double(toast.deadline), .double(toast.duration), .double(CACurrentMediaTime())
                ])
            }
        }
        downloadsChanged = false
        undoChanged = false
        screen.view.performPresentationUpdate {
            screen.handle("place", [dock.value, .double(transition.duration)])
        }
    }
}
