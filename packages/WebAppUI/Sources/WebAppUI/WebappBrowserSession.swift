import InlineStickerLayer; import PlatformServices
import AppAnalytics
import Foundation
import InputDataUI
import Strings
import LockdownMode
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomAppKit; import FoundationUtils
import WebKit
import BrowserFind

final class WebappBrowser: Window {
    private var hostedSize: NSSize = .zero
    private var onLayoutSize: ((NSSize) -> Void)?

    init(parent: Window) {
        let windowFrame = parent.frame
        let screen = Platform.current.screens.main?.frame ?? windowFrame
        let size = NSMakeSize(420, min(420 + 420 * 0.7, screen.height - 60))
        let rect = NSRect(origin: NSPoint(x: windowFrame.origin.x + (windowFrame.width - size.width) / 2, y: windowFrame.origin.y + (windowFrame.height - size.height) / 2), size: size)
        super.init(contentRect: rect, styleMask: [.fullSizeContentView, .titled, .borderless, .resizable], backing: .buffered, defer: true)
        minSize = rect.size
        modalInset = 10
        modalPresentationParent = parent
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        isMovableByWindowBackground = true
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isReleasedWhenClosed = false
    }

    func host(_ view: NSView, onLayoutSize: @escaping (NSSize) -> Void) {
        self.onLayoutSize = onLayoutSize
        if contentView !== view {
            view.wantsLayer = true
            view.allowedTouchTypes = [.direct]
            contentView = view
        }
        hostedSize = view.bounds.size
        onLayoutSize(hostedSize)
    }


    override func layoutIfNeeded() {
        super.layoutIfNeeded()
        if let size = contentView?.bounds.size, size != hostedSize, let onLayoutSize {
            hostedSize = size
            onLayoutSize(size)
        }
        for button: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = !isFullScreen
        }
    }
}

public final class WebappBrowserController {
    public let context: any AccountContextProtocol
    public private(set) var markAsDeinit: Bool = false

    private var _window: WebappBrowser?
    private let screen: LoomScreenController
    private let session: WebappBrowserSession
    private var visibilityGeneration: UInt64 = 0
    private var isHidden = true
    private var pendingDismiss: (() -> Void)?

    public var window: Window? { _window }
    public var publicState: Signal<[BrowserTabData], NoError> { session.publicState }

    public init?(context: any AccountContextProtocol, initialTab: BrowserTabData.Data? = nil, initialUniqueId: BrowserTabData.Unique? = nil, analyticsContext: AnalyticsContext? = nil) {
        let initialOrigin = initialTab.map { BrowserAnalyticsOrigin(account: context, data: $0, inherited: analyticsContext) }
        let browserWindow = WebappBrowser(parent: context.window)
        let session = WebappBrowserSession(context: context, window: browserWindow, initialTab: initialTab, initialUniqueId: initialUniqueId, initialAnalyticsOrigin: initialOrigin)
        guard let key = session.register(),
              let screen = LoomScreens.controller("webapp.browser", context: context, state: ["session": .string(key)], native: ["media": { [weak session] element, _ in session?.makeMedia(element) } as LoomNativeControlFactory, "layers": { [weak session] in session?.hostedLayer($0) } as LoomHostedLayerFactory, "images": session.images as Any]) as? LoomScreenController else { return nil }
        screen.onPublish = { [weak session] in session?.perform($0) }
        screen.barHeight = 0
        screen.analyticsContext = initialOrigin?.context ?? analyticsContext ?? Analytics.shared.unresolvedContext()
        self.context = context; self._window = browserWindow; self.screen = screen; self.session = session
        session.attach(owner: self, screen: screen)
    }

    func addConfirmed(_ tab: BrowserTabData.Data, uniqueId: BrowserTabData.Unique? = nil, analyticsContext: AnalyticsContext?) {
        session.addConfirmed(tab, uniqueId: uniqueId, analyticsContext: analyticsContext)
    }

    public func makeKeyAndOrderFront() {
        guard !markAsDeinit, let browser = _window else { return }
        if isHidden { show() } else { browser.makeKeyAndOrderFront(nil) }
    }

    public func closeTab() { session.requestCloseTab(nil, checkConfirm: false) }
    func removeTab(_ unique: BrowserTabData.Unique) { session.removeTab(unique) }

    public func show() {
        guard !markAsDeinit, let browser = _window else { return }
        visibilityGeneration &+= 1
        let wasHidden = isHidden
        isHidden = false
        screen.loadViewIfNeeded()
        browser.host(screen.view) { [weak screen] in screen?.viewDidResized($0) }
        if wasHidden { screen.viewWillAppear(true) }
        _ = screen.handle("present")
        browser.makeKeyAndOrderFront(nil)
        if wasHidden { screen.viewDidAppear(true) }
        browser.onToggleFullScreen = { [weak self] in self?.session.setFullscreen($0) }
    }

    public func hide(_ completion: @escaping () -> Void, close: Bool = true) {
        guard !markAsDeinit, let browser = _window else { completion(); return }
        markAsDeinit = close
        isHidden = true
        visibilityGeneration &+= 1
        let generation = visibilityGeneration
        if close {
            session.cancelAllPendingPageActions()
            LoomModals.closeAll(in: browser)
        }
        screen.viewWillDisappear(true)
        var completed = false
        let finish: () -> Void = { [weak self] in
            guard !completed else { return }
            completed = true
            if let self {
                guard self.visibilityGeneration == generation, self._window === browser else { completion(); return }
                browser.orderOut(nil)
                self.screen.viewDidDisappear(true)
                if close {
                    self.session.teardown()
                    self._window = nil
                }
            } else {
                browser.orderOut(nil)
            }
            completion()
        }
        pendingDismiss = finish
        if !screen.handle("dismiss") { dismissed() }
    }

    func dismissed() {
        let finish = pendingDismiss
        pendingDismiss = nil
        finish?()
    }

    deinit { session.teardown() }
}

final class WebappBrowserSession {
    struct Snapshot: Equatable {
        var tabs: [BrowserTabData] = []
        var fullscreen: Bool = false
        var shakeId: String = ""
        var shakeSeq: Int = 0
        var themeVersion: Int = 0
        var pageReadyIds: Set<String> = []
        var faviconVersion: Int = 0

        var selected: BrowserTabData? { tabs.first(where: { $0.selected }) }

        func withNewTab(_ data: BrowserTabData.Data, unique: BrowserTabData.Unique, external: WebpageModalState?) -> (Snapshot, BrowserTabData?) {
            var next = self
            for i in next.tabs.indices { next.tabs[i].selected = false }
            if let index = next.tabs.firstIndex(where: { $0.unique == unique }) {
                next.tabs[index].selected = true
                return (next, nil)
            }
            let tab = BrowserTabData(index: next.tabs.count, unique: unique, data: data, external: external, selected: true)
            next.tabs.append(tab)
            return (next, tab)
        }

        mutating func select(_ unique: BrowserTabData.Unique) {
            for i in tabs.indices { tabs[i].selected = tabs[i].unique == unique }
        }

        mutating func select(index: Int) {
            guard tabs.indices.contains(index) else { return }
            for i in tabs.indices { tabs[i].selected = i == index }
        }

        mutating func setLoading(_ unique: BrowserTabData.Unique, _ loadingState: BrowserTabData.LoadingState) {
            if let index = tabs.firstIndex(where: { $0.unique == unique }) { tabs[index].loadingState = loadingState }
        }

        mutating func setExternal(_ unique: BrowserTabData.Unique, _ external: WebpageModalState) {
            guard let index = tabs.firstIndex(where: { $0.unique == unique }) else { return }
            if tabs[index].external?.favicon !== external.favicon { faviconVersion += 1 }
            tabs[index].external = external
        }

        mutating func close(_ unique: BrowserTabData.Unique, id: String) {
            if let index = tabs.firstIndex(where: { $0.unique == unique }) {
                let wasSelected = tabs.remove(at: index).selected
                let selectedIndex = index == tabs.count ? tabs.count - 1 : index
                for i in tabs.indices {
                    tabs[i].index = i
                    if wasSelected { tabs[i].selected = selectedIndex == i }
                }
            }
            pageReadyIds.remove(id)
        }
    }

    let context: any AccountContextProtocol
    private var siteImages: [String: CGImage] = [:]
    private(set) lazy var images: any LoomPeerAvatarSource = {
        let sites = LoomChainedImageSource(.prefix("browserSite:"), fallback: (context as? LoomUIContextProviding)?.loomImages, fallbackOptions: .always, forwardsInlineMedia: false) { [weak self] name, _, _, _, update in
            update(self?.siteImages[name], false)
            return nil
        }
        return LoomPeerAvatars.make(account: context.account, fallback: sites, placeholderFont: { _ in .avatar(8) })
    }()
    private let toolbarLottieHost: (any BrowserToolbarLottieHost)?
    private var menuApps: [String: EnginePeer] = [:]
    private weak var window: WebappBrowser?
    private weak var owner: WebappBrowserController?
    private weak var screen: LoomScreenController?

    private var initialTab: BrowserTabData.Data?
    private var initialUniqueId: BrowserTabData.Unique?
    private var initialAnalyticsOrigin: BrowserAnalyticsOrigin?

    private let statePromise = ValuePromise<Snapshot>(Snapshot(), ignoreRepeated: true)
    private let stateValue = Atomic<Snapshot>(value: Snapshot())
    private let actionsDisposable = DisposableSet()
    private var started = false

    private var pages: [BrowserTabData.Unique: WebappBrowserPageEntry] = [:]
    let pageFind = BrowserPageFind()
    private let findResult = ValuePromise<Value>(.record(["status": .string("idle")]), ignoreRepeated: true)
    private let findKeys = NSObject()
    private var uniqueById: [String: BrowserTabData.Unique] = [:]
    private var idByUnique: [BrowserTabData.Unique: String] = [:]
    private var nextTabKey: Int = 1

    var publicState: Signal<[BrowserTabData], NoError> { statePromise.get() |> map { $0.tabs } }

    var recordSignal: Signal<Value, NoError> {
        statePromise.get() |> deliverOnMainQueue |> map { [weak self] snapshot in
            self?.makeRecord(snapshot) ?? .record(["fullscreen": .bool(false), "shakeId": .string(""), "shakeSeq": .int(0), "tabs": .list([])])
        }
    }

    init(context: any AccountContextProtocol, window: WebappBrowser?, initialTab: BrowserTabData.Data?, initialUniqueId: BrowserTabData.Unique?, initialAnalyticsOrigin: BrowserAnalyticsOrigin?) {
        self.context = context; self.window = window; self.initialTab = initialTab
        self.initialUniqueId = initialUniqueId; self.initialAnalyticsOrigin = initialAnalyticsOrigin
        self.toolbarLottieHost = BrowserHooks.shared.makeToolbarLottieHost()
        pageFind.onStatusChange = { [weak self] status in
            self?.findResult.set(.record(["status": .string(status)]))
        }
    }

    deinit { actionsDisposable.dispose() }

    func register() -> String? {
        guard let (key, close) = BrowserHooks.shared.browser?(context, recordSignal, findResult.get(), { [weak self] in self?.start() }) else { return nil }
        actionsDisposable.add(ActionDisposable(action: close))
        return key
    }

    func perform(_ value: Value) {
        guard case let .list(command) = value, let name = command.first?.asString else { return }
        let args = Array(command.dropFirst())
        switch name {
        case "selectTab" where args.count == 1: selectTab(id: args[0].text)
        case "selectIndex": if let index = args.first?.asInt { selectAtIndex(index) }
        case "back" where args.count == 1: backPressed(id: args[0].text)
        case "reload": reloadSelected()
        case "closeTab" where args.count == 1: performCloseTab(id: args[0].text)
        case "closeAll": BrowserStateContext.get(context).closeAll()
        case "moreMenu" where args.count == 2: showMoreMenu(anchor: args[0].text, handler: args[1].text)
        case "tabMenu" where args.count == 2: showTabMenu(id: args[0].text, handler: args[1].text)
        case "pageMenuPick" where args.count == 2: pageMenuPick(id: args[0].text, item: args[1])
        case "openApp" where args.count == 1: openApp(peerId: args[0].text)
        case "hideAll": hideAll()
        case "find": find(args.first?.asString ?? "")
        case "findNext": pageFind.navigate(backwards: args.first?.isTruthy ?? false)
        case "closeFind": pageFind.close()
        case "dismissed": dismissed()
        default: break
        }
    }

    func attach(owner: WebappBrowserController, screen: LoomScreenController) {
        self.owner = owner; self.screen = screen
        installFindKeys()
    }

    func find(_ query: String) {
        pageFind.find(query, in: stateValue.with { $0.selected }.flatMap { pages[$0.unique]?.findTarget })
    }

    private func installFindKeys() {
        guard let window else { return }
        window.removeAllHandlers(for: findKeys)
        let route: (String) -> KeyHandlerResult = { [weak self] name in
            self?.screen?.loomView?.handleTaking("key", [.string(name)]) == true ? .invoked : .rejected
        }
        window.set(handler: { route($0.modifiers.contains(.shift) ? "findPrevious" : "findNext") }, with: findKeys, for: .G, priority: .medium, modifierFlags: [.command])
        window.set(handler: { route($0.modifiers.contains(.shift) ? "findShiftReturn" : "findReturn") }, with: findKeys, for: .Return, priority: .modal)
        window.set(escape: { [weak window] _ in
            (window?.firstResponder as? NSTextView)?.hasMarkedText() == true ? .invokeNext : route("escape")
        }, with: findKeys, priority: .modal)
    }

    func start() {
        guard !started else { return }
        started = true
        WKWebsiteDataStore.default().removeData(ofTypes: [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache], modifiedSince: Date(timeIntervalSince1970: 0), completionHandler: {})
        actionsDisposable.add((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] appearance in
            guard let self else { return }
            self.pages.values.forEach { $0.updateLocalizationAndTheme(theme: appearance.presentation) }
            self.updateState { $0.themeVersion += 1 }
        }))
        if let initialTab {
            insertTab(initialTab, inheritedOrigin: initialAnalyticsOrigin, uniqueId: initialUniqueId)
            self.initialTab = nil; self.initialUniqueId = nil; self.initialAnalyticsOrigin = nil
        }
    }

    func teardown() {
        window?.removeAllHandlers(for: findKeys)
        pageFind.close()
        actionsDisposable.dispose()
        pages.values.forEach { $0.dispose() }
        pages.removeAll()
    }

    func cancelAllPendingPageActions() {
        Array(pages.values).forEach { $0.cancelPendingPageActions() }
    }

    private func updateState(_ f: (inout Snapshot) -> Void) {
        let updated = stateValue.modify { var next = $0; f(&next); return next }
        statePromise.set(updated)
        if let selected = updated.selected {
            window?.setAccessibilityTitle(selected.titleText)
            if let entry = pages[selected.unique] { screen?.analyticsContext = entry.analyticsOrigin.context }
        } else {
            screen?.analyticsContext = Analytics.shared.privacyContext(peerId: context.peerId)
        }
    }

    private func tabId(for unique: BrowserTabData.Unique) -> String {
        if let existing = idByUnique[unique] { return existing }
        let id = "t\(nextTabKey)"; nextTabKey += 1
        idByUnique[unique] = id; uniqueById[id] = unique
        return id
    }

    private func checkLockdownAllowed(_ data: BrowserTabData.Data) -> Bool {
        guard LockdownMode.effectiveRule(for: data.lockdownCategory, scope: data.lockdownScope) != .never else {
            let information = data.lockdownCategory == .miniApps ? L.lockdown.blockedMiniApps : L.lockdown.blockedLinks
            LoomAppUI.toast(information, for: window ?? context.window)
            return false
        }
        return true
    }

    func addConfirmed(_ tab: BrowserTabData.Data, uniqueId: BrowserTabData.Unique?, analyticsContext: AnalyticsContext?) {
        guard checkLockdownAllowed(tab) else { return }
        let origin = BrowserAnalyticsOrigin(account: context, data: tab, inherited: analyticsContext)
        origin.perform {
            if let uniqueId, let webpage = pages[uniqueId] {
                webpage.inheritAnalyticsOrigin(origin)
                select(uniqueId)
                _ = webpage.add(tab)
            } else {
                insertTab(tab, inheritedOrigin: origin, uniqueId: uniqueId)
            }
        }
    }

    func insertTab(_ data: BrowserTabData.Data, inheritedOrigin: BrowserAnalyticsOrigin?, uniqueId: BrowserTabData.Unique?) {
        guard checkLockdownAllowed(data) else { return }
        let currentOrigin = stateValue.with { $0.selected }.flatMap { pages[$0.unique]?.analyticsOrigin }
        let origin = BrowserAnalyticsOrigin(account: context, data: data, inherited: (inheritedOrigin ?? currentOrigin)?.context)
        let unique = uniqueId ?? data.newUniqueId

        origin.perform {
            guard checkLockdownAllowed(data) else { return }
            let state = stateValue.with { $0 }
            let selectedId = state.selected?.unique
            let (nextState, insertedData) = state.withNewTab(data, unique: unique, external: BrowserStateContext.get(context).getExternal(unique))

            if let insertedData {
                let entry = WebappBrowserPageEntry(data: insertedData, id: tabId(for: unique), context: context, session: self, analyticsOrigin: origin)
                pages[unique] = entry
                updateState { $0 = nextState }
                BrowserStateContext.get(context).add(.init(tabdata: insertedData))
                entry.startLoading()
            } else {
                pages[unique]?.inheritAnalyticsOrigin(origin)
                let added = pages[unique]?.add(data) ?? false
                if selectedId == unique, !added {
                    let id = tabId(for: unique)
                    updateState { $0.shakeId = id; $0.shakeSeq += 1 }
                } else {
                    updateState { $0 = nextState; $0.select(unique) }
                }
            }
        }
    }

    func select(_ unique: BrowserTabData.Unique) { updateState { $0.select(unique) } }
    func selectTab(id: String) { if let unique = uniqueById[id] { select(unique) } }
    func selectAtIndex(_ index: Int) { updateState { $0.select(index: index) } }

    func setFullscreen(_ value: Bool) {
        updateState { $0.fullscreen = value }
        if let unique = stateValue.with({ $0.selected?.unique }) { pages[unique]?.fullscreenChanged(value) }
    }

    func setLoadingState(_ unique: BrowserTabData.Unique, _ state: BrowserTabData.LoadingState) { updateState { $0.setLoading(unique, state) } }

    func setExternalState(_ unique: BrowserTabData.Unique, _ external: WebpageModalState) {
        updateState { $0.setExternal(unique, external) }
        BrowserStateContext.get(context).setExternalState(unique, external: external)
    }

    func markPageReady(id: String) { updateState { $0.pageReadyIds.insert(id) } }
    func externalState(for unique: BrowserTabData.Unique) -> WebpageModalState? { stateValue.with { $0.tabs.first(where: { $0.unique == unique })?.external } }

    func makeLinkManager(for unique: BrowserTabData.Unique) -> BrowserLinkManager {
        BrowserLinkManager(context: context, window: window, unique: unique, session: self, analyticsOrigin: pages[unique]?.analyticsOrigin)
    }

    func backPressed(id: String) { if let unique = uniqueById[id] { pages[unique]?.backPressed() } }
    func reloadSelected() { if let unique = stateValue.with({ $0.selected?.unique }) { pages[unique]?.reloadPage() } }

    func requestCloseTab(_ unique: BrowserTabData.Unique?, checkConfirm: Bool) {
        let id = unique.flatMap { idByUnique[$0] } ?? ""
        if screen?.handle("requestClose", [.string(id), .bool(checkConfirm)]) == true { return }
        performCloseTab(id: id)
    }

    func performCloseTab(id: String) {
        let unique = id.isEmpty ? stateValue.with { $0.selected?.unique } : uniqueById[id]
        let data = stateValue.with { $0.tabs.first(where: { $0.unique == unique }) }
        guard owner?.markAsDeinit == false, let unique, let data, let entry = pages[unique] else { return }
        let origin = BrowserAnalyticsOrigin(account: context, data: data.data, inherited: entry.analyticsOrigin.context)
        BrowserDecision(origin: origin).resolve { [weak self, weak entry] in
            guard let self, self.owner?.markAsDeinit == false, let entry, self.pages[unique] === entry,
                  self.stateValue.with({ $0.tabs.contains(where: { $0.unique == unique }) }) else { return }
            if self.stateValue.with({ $0.tabs.count }) == 1, let window = self.window, !LoomModals.has(in: window) {
                if window.isFullScreen {
                    window.toggleFullScreen(nil)
                } else if BrowserStateContext.get(self.context).browser === self.owner {
                    BrowserStateContext.get(self.context).hide()
                }
            } else {
                entry.cancelPendingPageActions()
                let key = self.idByUnique[unique] ?? id
                self.updateState { $0.close(unique, id: key) }
                self.pages.removeValue(forKey: unique)
                BrowserStateContext.get(self.context).cancelJoinChatOperation(uniqueId: unique)
            }
        }
    }

    func removeTab(_ unique: BrowserTabData.Unique) {
        guard owner?.markAsDeinit == false, let entry = pages[unique] else { return }
        entry.cancelPendingPageActions()
        let key = idByUnique[unique] ?? ""
        updateState { $0.close(unique, id: key) }
        pages.removeValue(forKey: unique)
        if stateValue.with({ $0.tabs.isEmpty }), BrowserStateContext.get(context).browser === owner {
            BrowserStateContext.get(context).hide(close: true, cancelJoinOperations: false)
        }
    }

    private func pageMenuItems(for item: BrowserTabData) -> Value {
        item.selected ? (pages[item.unique]?.menuItems() ?? .list([])) : .list([])
    }

    func showTabMenu(id: String, handler: String) {
        guard let unique = uniqueById[id], let item = stateValue.with({ $0.tabs.first(where: { $0.unique == unique }) }),
              let view = screen?.loomView else { return }
        let facts: Value = .record([
            "id": .string(id),
            "page": pageMenuItems(for: item),
            "fullscreen": .bool(window?.isFullScreen != false),
        ])
        var options = LoomMenuOptions(event: view.menuEvent)
        options.images = images
        view.withMenu(options) {
            _ = view.handle(handler, [facts])
        }
    }

    func pageMenuPick(id: String, item: Value) {
        guard let unique = uniqueById[id], stateValue.with({ $0.tabs.first(where: { $0.unique == unique })?.selected == true }) else { return }
        pages[unique]?.menuPick(item)
    }

    func openApp(peerId: String) {
        guard let peer = menuApps[peerId] else { return }
        BrowserStateContext.get(context).open(tab: .mainapp(bot: peer, source: .generic))
    }

    func hideAll() {
        BrowserStateContext.get(context).hide()
    }

    func showMoreMenu(anchor: String, handler: String) {
        guard let view = screen?.loomView, let window = view.window,
              let event = moreMenuEvent(anchor: anchor, view: view, window: window) else { return }
        let anchorView = view.interactionView(id: anchor) ?? view
        let signal = BrowserStateContext.get(context).fullState() |> take(1) |> deliverOnMainQueue
        actionsDisposable.add(signal.startStrict(next: { [weak self, weak view, weak anchorView] webapps in
            guard let self, let view, let anchorView else { return }
            var apps: [String: EnginePeer] = [:]
            var peers: [Peer] = []
            let appRecord: (BrowserStateContext.FullState.Recommended) -> Value? = { webapp in
                guard let user = webapp.peer._asPeer() as? TelegramUser else { return nil }
                let id = String(user.id.toInt64())
                apps[id] = webapp.peer
                peers.append(user)
                var record: [String: Value] = ["id": .string(id), "peer": WebAppLoomPeer.model(user)]
                if let count = user.subscriberCount { record["subscribers"] = .int(Int(count)) }
                if let size = PremiumStatusControl.controlSize(user, false, left: false) {
                    record["status"] = .record(["width": .double(Double(size.width)), "height": .double(Double(size.height))])
                }
                return .record(LoomRecord(record))
            }
            self.menuApps = apps
            if !peers.isEmpty { self.images.update(peers) }
            let selected = self.stateValue.with { $0.selected }
            let facts: Value = .record([
                "page": selected.map { self.pageMenuItems(for: $0) } ?? .list([]),
                "selectedId": .string(selected.flatMap { self.idByUnique[$0.unique] } ?? ""),
                "hasSelected": .bool(selected != nil),
                "fullscreen": .bool(self.window?.isFullScreen != false),
                "recent": .list(webapps.recentUsedApps.compactMap(appRecord)),
                "recommended": .list(webapps.recommended.compactMap(appRecord)),
                "tabCount": .int(self.stateValue.with { $0.tabs.count }),
            ])
            var options = LoomMenuOptions(event: event, anchor: anchorView, betterInside: true)
            options.images = self.images
            view.withMenu(options) {
                _ = view.handle(handler, [facts])
            }
        }))
    }

    private func moreMenuEvent(anchor: String, view: LoomView, window: NSWindow) -> PlatformInputEvent? {
        view.menuEvent ?? Platform.current.input.pressEvent(in: window, at: view.convert(view.element(id: anchor).map { let r = view.rect(of: $0); return NSPoint(x: r.midX, y: r.midY) }
            ?? NSPoint(x: view.bounds.maxX - 25, y: 25), to: nil))
    }

    func dismissed() { owner?.dismissed() }

    func pageEntry(for id: String) -> WebappBrowserPageEntry? { uniqueById[id].flatMap { pages[$0] } }

    func makeMedia(_ element: Element) -> LoomNativeControl? {
        let prefix = "webBrowser:content:"
        return element.style.image.hasPrefix(prefix) ? WebappBrowserPageControl(entry: pageEntry(for: String(element.style.image.dropFirst(prefix.count)))) : nil
    }

    func hostedLayer(_ element: Element) -> LoomHostedLayer? { toolbarLottieHost?.hostedLayer(element) }

    private func makeRecord(_ snapshot: Snapshot) -> Value {
        let peers = snapshot.tabs.compactMap { $0.peer?._asPeer() }
        if !peers.isEmpty { images.update(peers) }
        let tabValues: [Value] = snapshot.tabs.map { tab in
            let id = tabId(for: tab.unique)
            let peer = tab.peer?._asPeer()
            let siteIcon: String
            if tab.external?.isSite == true, let image = tab.external?.favicon {
                siteIcon = "browserSite:\(id):\(tab.selected ? 1 : 0):\(snapshot.themeVersion):\(snapshot.faviconVersion)"
                if siteImages.count > 64 { siteImages.removeAll(keepingCapacity: true) }
                siteImages[siteIcon] = image
            } else {
                siteIcon = ""
            }
            let page = tab.external
            let loadingState: String = switch tab.loadingState { case .none: "none"; case .loading: "loading"; case .error: "error" }
            return .record([
                "id": .string(id),
                "selected": .bool(tab.selected),
                "request": pages[tab.unique]?.request.map(Value.string) ?? .null,
                "origin": Self.originRecord(tab.data),
                "pageTitle": page?.title.map(Value.string) ?? .null,
                "subtitle": page?.subtitle.map(Value.string) ?? .null,
                "pageURL": Self.urlRecord(page?.url),
                "peer": peer.map(Self.peerRecord) ?? .null,
                "siteIcon": .string(siteIcon),
                "isSite": .bool(page?.isSite == true),
                "loadingState": .string(loadingState),
                "pageLoading": .bool(page?.isLoading == true),
                "pageError": .bool(page?.error != nil),
                "pageReady": .bool(snapshot.pageReadyIds.contains(id)),
                "isBackButton": .bool(page?.isBackButton == true),
                "needConfirmation": .bool(page?.needConfirmation == true),
                "backgroundColor": page?.backgroundColor.map(Value.string) ?? .null,
            ])
        }
        return .record(["fullscreen": .bool(snapshot.fullscreen), "shakeId": .string(snapshot.shakeId), "shakeSeq": .int(snapshot.shakeSeq), "tabs": .list(tabValues)])
    }

    private static func originRecord(_ data: BrowserTabData.Data) -> Value {
        switch data {
        case let .mainapp(peer, _), let .simple(peer, _, _, _), let .webapp(peer, _, _, _, _, _, _, _):
            return ["kind": "bot", "peer": WebAppLoomPeer.model(peer._asPeer())]
        case let .straight(_, _, title, _):
            return ["kind": "straight", "title": .string(title)]
        case let .tonsite(url):
            return ["kind": "tonsite", "url": .string(url), "host": URL(string: url).map { .string($0.host ?? "") } ?? .null]
        case .instantView: return ["kind": "instantView"]
        case .game: return ["kind": "game"]
        }
    }

    private static func urlRecord(_ raw: String?) -> Value {
        guard let raw, let url = URL(string: raw), let components = URLComponents(url: url, resolvingAgainstBaseURL: false), let host = components.host else { return .null }
        return ["host": .string(host), "path": .string(components.path), "query": .string(components.query ?? ""), "fragment": .string(components.fragment ?? "")]
    }

    private static func peerRecord(_ peer: Peer) -> Value {
        let verification = PremiumStatusControl.controlSize(peer, false, left: true)
        let status = PremiumStatusControl.controlSize(peer, false, left: false)
        return [
            "id": .string(String(peer.id.toInt64())),
            "emojiStatus": .bool(peer.emojiStatus != nil),
            "verified": .bool(peer.isVerified),
            "scam": .bool(peer.isScam),
            "fake": .bool(peer.isFake),
            "premium": .bool(peer.isPremium),
            "verificationWidth": verification.map { .double(Double($0.width)) } ?? .null,
            "statusWidth": status.map { .double(Double($0.width)) } ?? .null,
        ]
    }
}

final class WebappBrowserPageEntry {
    private let data: BrowserTabData
    private let id: String
    private let context: any AccountContextProtocol
    private weak var session: WebappBrowserSession?
    private(set) var controller: LoomScreenHost?
    private(set) var page: BrowserPage?
    var findTarget: (any BrowserPageFindTarget)? { page?.findTarget }
    private let disposable = MetaDisposable()
    private let externalStateDisposable = MetaDisposable()
    private(set) var request: String?
    private var cancel: (() -> Void)?
    let analyticsOrigin: BrowserAnalyticsOrigin

    init(data: BrowserTabData, id: String, context: any AccountContextProtocol, session: WebappBrowserSession, analyticsOrigin: BrowserAnalyticsOrigin) {
        self.data = data; self.id = id; self.context = context; self.session = session; self.analyticsOrigin = analyticsOrigin
    }

    deinit { dispose() }
    func dispose() {
        cancel?()
        cancel = nil
        request = nil
        disposable.dispose()
        externalStateDisposable.dispose()
    }

    func inheritAnalyticsOrigin(_ origin: BrowserAnalyticsOrigin) {
        analyticsOrigin.inherit(origin)
        if let controller { analyticsOrigin.bind(controller) }
    }

    func menuItems() -> Value { page?.menuItems() ?? .list([]) }
    func menuPick(_ id: Value) { page?.menuPick(id) }
    func backPressed() { page?.backButtonPressed() }
    func reloadPage() { page?.reloadPage() }
    func add(_ tab: BrowserTabData.Data) -> Bool { analyticsOrigin.perform { page?.add(tab) ?? false } }
    func cancelPendingPageActions() { analyticsOrigin.perform { page?.cancelPendingPageActions() } }
    func fullscreenChanged(_ isFullscreen: Bool) { page?.fullscreenChanged(isFullscreen) }
    func updateLocalizationAndTheme(theme: PresentationTheme) { controller?.updateLocalizationAndTheme(theme: theme) }

    func startLoading() {
        let presentation = analyticsOrigin.context.beginPresentation(); defer { presentation.end() }
        guard let session else { return }
        let pending = data.data.peer.flatMap { peer in
            BrowserHooks.shared.prepareWebApp?(context, data.data, peer._asPeer().botInfo?.flags.contains(.canBeAddedToAttachMenu) == true, generateWebAppThemeParams(theme))
        }
        if let pending {
            request = pending.0
            cancel = pending.1
        } else {
            session.setLoadingState(data.unique, .loading)
        }
        let manager = session.makeLinkManager(for: data.unique)
        switch data.data {
        case let .tonsite(url):
            finish(WebsitePage(context: context, url: url, browser: manager))
        case let .instantView(url, webPage, anchor):
            finish(InstantViewPage(webPage: webPage, context: context, url: url, anchor: anchor, browser: manager).map { WebpageModalPage(controller: $0.screen, page: $0) })
        case let .game(url, _, messageId):
            finish(WebGamePage(context: context, messageId: messageId, gameUrl: url, browser: manager))
        case .mainapp, .simple, .straight, .webapp:
            guard let pending else {
                session.setLoadingState(data.unique, .error(.generic))
                return
            }
            let signal = makeWebViewController(context: context, result: pending.2, data: data.data, unique: data.unique, analyticsOrigin: analyticsOrigin, makeLinkManager: { [weak session] in
                session?.makeLinkManager(for: $0)
            }) |> deliverOnMainQueue
            disposable.set(analyticsOrigin.preserving(signal).startStrict(next: { [weak self] result in
                guard let self else { return }
                self.request = nil
                self.finish(result)
            }, error: { [weak self] error in
                guard let self else { return }
                self.request = nil
                self.session?.setLoadingState(self.data.unique, .error(error))
            }))
            session.setLoadingState(data.unique, .loading)
        }
    }

    private func finish(_ built: WebpageModalPage?) {
        guard let built else {
            session?.setLoadingState(data.unique, .error(.generic))
            return
        }
        analyticsOrigin.bind(built.controller)
        controller = built.controller; page = built.page
        externalStateDisposable.set(analyticsOrigin.preserving(built.page.externalState).startStrict(next: { [weak self] state in
            guard let self else { return }
            self.session?.setExternalState(self.data.unique, state)
        }))
        session?.markPageReady(id: id)
        session?.setLoadingState(data.unique, .none)
    }
}

private func makeWebViewController(context: any AccountContextProtocol, result: Signal<(RequestWebViewResult, AttachMenuBot?, BotAppSettings?), RequestWebViewError>, data: BrowserTabData.Data, unique: BrowserTabData.Unique, analyticsOrigin: BrowserAnalyticsOrigin, makeLinkManager: @escaping (BrowserTabData.Unique) -> BrowserLinkManager?) -> Signal<WebpageModalPage, RequestWebViewError> {
    guard let bot = data.peer?._asPeer() else { return .fail(.generic) }
    let canBeAttach = bot.botInfo?.flags.contains(.canBeAddedToAttachMenu) ?? false

    return Signal { subscriber in
        let botData: (RequestWebViewResult, String) -> WebpageModalBotData = {
            .init(bot: bot, buttonText: $1, keepAliveSignal: $0.keepAliveSignal, sameOrigin: $0.flags.contains(.sameOrigin))
        }
        return analyticsOrigin.preserving(result).start(next: { values in
            let (view, attach, settings) = values
            let url = view.url
            let requestData: WebpageModalRequestData
            switch data {
            case let .mainapp(_, source): requestData = .simple(url: url, botdata: botData(view, ""), source: source)
            case let .simple(_, _, button, source): requestData = .simple(url: url, botdata: botData(view, button), source: source)
            case let .webapp(_, _, button, _, _, _, _, _): requestData = .normal(url: url, botdata: botData(view, button))
            case .straight: requestData = .normal(url: url, botdata: botData(view, ""))
            default: subscriber.putError(.generic); return
            }
            let thumbFile = (canBeAttach ? attach?.icons[.macOSAnimated] : nil) ?? BrowserHooks.shared.folderBotThumbFile()
            let hasSettings = attach?.flags.contains(.hasSettings) ?? false
            if let entry = analyticsMiniAppEntry(data) { Analytics.shared.send(AnalyticsEvents.botMiniAppOpen(entry: entry)) }
            guard let page = WebpageBrowserPage(context: context, url: url, title: bot.displayTitle, requestData: requestData, thumbFile: thumbFile, fromMenu: true, hasSettings: hasSettings, browser: makeLinkManager(unique), settings: settings) else {
                subscriber.putError(.generic)
                return
            }
            analyticsOrigin.bind(page.controller)
            subscriber.putNext(page)
            subscriber.putCompletion()
        }, error: { subscriber.putError($0) })
    }
}

private func analyticsMiniAppEntry(_ data: BrowserTabData.Data) -> AnalyticsEvents.BotMiniAppOpenEntry? {
    switch data {
    case let .mainapp(_, source): if case .inline = source { return .link }; return .mainApp
    case let .webapp(_, _, buttonText, _, _, _, _, fromMenu): return fromMenu ? .menuButton : (buttonText.isEmpty ? .attach : .inlineButton)
    case let .simple(_, _, _, source): if case .settings = source { return .sideMenu }; return .inlineButton
    case .straight: return .link
    case .tonsite, .instantView, .game: return nil
    }
}

private final class WebappBrowserPageControl: LoomNativeControl {
    private let controller: LoomScreenHost
    private let instantView: InstantViewPage?
    private var appeared = false
    var view: NSView { controller.view }
    var followsAncestorOpacity: Bool { true }
    var followsAncestorMotion: Bool { true }

    init?(entry: WebappBrowserPageEntry?) {
        guard let controller = entry?.controller else { return nil }
        self.controller = controller
        instantView = entry?.page as? InstantViewPage
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard !appeared else { return }
        appeared = true
        controller.viewWillAppear(animated)
        instantView?.willAppear(animated)
        controller.viewDidAppear(animated)
        instantView?.didAppear(animated)
    }

    deinit {
        guard appeared else { return }
        controller.viewWillDisappear(false)
        instantView?.willDisappear()
        controller.viewDidDisappear(false)
        instantView?.didDisappear()
    }
}
