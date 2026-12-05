import AlertsUI
import AppAnalytics
import Cocoa
import ColorPalette
import Foundation
import FoundationUtils
import InAppSettings
import InputDataUI
import KeyboardKey
import LocalAnimations
import Localization
import LockdownMode
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import PremiumStatusUI
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramLinks
import TelegramMedia
import TelegramTheme
import TelegramUtils
import TGUIKit
import WebKit

public final class WebappBrowser: Window {
    private var hostedSize: NSSize = .zero
    private var onLayoutSize: ((NSSize) -> Void)?
    fileprivate var findAction: ((NSTextFinder.Action) -> Bool)?

    public init(parent: Window) {
        let windowFrame = parent.frame
        let screen = NSScreen.main!
        let s = NSMakeSize(screen.frame.width + 20, screen.frame.height + 20)
        let size = NSMakeSize(420, min(420 + 420 * 0.7, s.height - 80))

        let originX = windowFrame.origin.x + (windowFrame.width - size.width) / 2
        let originY = windowFrame.origin.y + (windowFrame.height - size.height) / 2
        let rect = NSRect(origin: NSPoint(x: originX, y: originY), size: size)

        super.init(contentRect: rect, styleMask: [.fullSizeContentView, .titled, .borderless, .resizable], backing: .buffered, defer: true)

        self.minSize = rect.size

        self.modalInset = 10
        self.modalPresentationParent = parent

        self.isOpaque = false
        self.hasShadow = false
        self.backgroundColor = NSColor.clear
        self.isMovableByWindowBackground = true

        self.titlebarAppearsTransparent = true
        self.titleVisibility = .hidden

        self.isReleasedWhenClosed = false
    }

    public func host(_ view: NSView, onLayoutSize: @escaping (NSSize) -> Void) {
        self.onLayoutSize = onLayoutSize
        if contentView !== view {
            view.wantsLayer = true
            view.allowedTouchTypes = [.direct]
            contentView = view
        }
        hostedSize = view.bounds.size
        onLayoutSize(hostedSize)
    }

    public func show() {
        self.makeKeyAndOrderFront(nil)
        self.contentView?.layer?.animateAlpha(from: 0, to: 1, duration: 0.2, removeOnCompletion: false)
        self.contentView?.layer?.animateScaleSpring(from: 0.8, to: 1.0, duration: 0.2)
    }

    @discardableResult
    public func performPageFindAction(_ action: NSTextFinder.Action) -> Bool {
        findAction?(action) ?? false
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let action = browserFindAction(character: event.charactersIgnoringModifiers, modifiers: event.modifierFlags), performPageFindAction(action) { return true }
        if event.keyCode == 53, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           performPageFindAction(.hideFindInterface) { return true }
        return super.performKeyEquivalent(with: event)
    }

    public override func close() {
        _ = performPageFindAction(.hideFindInterface)
        super.close()
    }

    public override func layoutIfNeeded() {
        super.layoutIfNeeded()

        if let size = contentView?.bounds.size, size != hostedSize, let onLayoutSize {
            hostedSize = size
            onLayoutSize(size)
        }

        self.standardWindowButton(.closeButton)?.isHidden = !isFullScreen
        self.standardWindowButton(.miniaturizeButton)?.isHidden = !isFullScreen
        self.standardWindowButton(.zoomButton)?.isHidden = !isFullScreen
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

    public var window: Window? {
        return _window
    }

    public var publicState: Signal<[BrowserTabData], NoError> {
        return session.publicState
    }

    public convenience init?(context: any AccountContextProtocol, initialTab: BrowserTabData.Data? = nil) {
        self.init(context: context, initialTab: initialTab, analyticsContext: nil)
    }

    public convenience init?(context: any AccountContextProtocol, initialTab: BrowserTabData.Data? = nil, analyticsContext: AnalyticsContext?) {
        self.init(context: context, initialTab: initialTab, initialUniqueId: nil, analyticsContext: analyticsContext)
    }

    public init?(context: any AccountContextProtocol, initialTab: BrowserTabData.Data?, initialUniqueId: BrowserTabData.Unique?, analyticsContext: AnalyticsContext?) {
        let initialOrigin = initialTab.map { BrowserAnalyticsOrigin(account: context, data: $0, inherited: analyticsContext) }
        let browserWindow = WebappBrowser(parent: context.window)
        let session = WebappBrowserSession(context: context, window: browserWindow, initialTab: initialTab, initialUniqueId: initialUniqueId, initialAnalyticsOrigin: initialOrigin)
        guard let screen = WebappBrowserScreen(context: context, session: session) else {
            return nil
        }
        screen.analyticsContext = initialOrigin?.context ?? analyticsContext ?? Analytics.shared.unresolvedContext()
        self.context = context
        self._window = browserWindow
        self.screen = screen
        self.session = session
        session.attach(owner: self, screen: screen)
    }

    public func add(_ tab: BrowserTabData.Data, uniqueId: BrowserTabData.Unique? = nil) {
        add(tab, uniqueId: uniqueId, analyticsContext: nil)
    }

    public func add(_ tab: BrowserTabData.Data, uniqueId: BrowserTabData.Unique? = nil, analyticsContext: AnalyticsContext?) {
        if LockdownMode.effectiveRule(for: tab.lockdownCategory, scope: .extended) == .allow {
            addConfirmed(tab, uniqueId: uniqueId, analyticsContext: analyticsContext)
        } else {
            BrowserStateContext.get(context).open(tab: tab, uniqueId: uniqueId, analyticsContext: analyticsContext, scope: .extended)
        }
    }

    func addConfirmed(_ tab: BrowserTabData.Data, uniqueId: BrowserTabData.Unique? = nil, analyticsContext: AnalyticsContext?) {
        session.addConfirmed(tab, uniqueId: uniqueId, analyticsContext: analyticsContext)
    }

    public func makeKeyAndOrderFront() {
        guard !markAsDeinit, let browser = _window else { return }
        if isHidden {
            show()
        } else {
            browser.makeKeyAndOrderFront(nil)
        }
    }

    public func closeTab() {
        session.requestCloseTab(nil, checkConfirm: false)
    }

    public func closeTab(_ unique: BrowserTabData.Unique) {
        session.requestCloseTab(unique, checkConfirm: false)
    }

    func removeTab(_ unique: BrowserTabData.Unique) {
        session.removeTab(unique)
    }

    public func show() {
        guard !markAsDeinit, let browser = _window else { return }
        visibilityGeneration &+= 1
        let wasHidden = isHidden
        isHidden = false
        screen.loadViewIfNeeded()

        browser.host(screen.view) { [weak screen] size in
            screen?.viewDidResized(size)
        }
        if wasHidden {
            screen.viewWillAppear(true)
        }
        browser.show()
        if wasHidden {
            screen.viewDidAppear(true)
        }

        browser.onToggleFullScreen = { [weak self] value in
            self?.session.setFullscreen(value)
        }
    }

    public func hide(_ completion: @escaping () -> Void, close: Bool = true) {
        guard !markAsDeinit, let browser = _window else {
            completion()
            return
        }
        markAsDeinit = close
        isHidden = true
        visibilityGeneration &+= 1
        let generation = visibilityGeneration
        if close {
            session.cancelAllPendingPageActions()
            closeAllModals(window: browser)
        }

        screen.viewWillDisappear(true)

        var completed = false
        let finish: () -> Void = { [weak self] in
            guard !completed else { return }
            completed = true
            if let self {
                guard self.visibilityGeneration == generation, self._window === browser else {
                    completion()
                    return
                }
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
        if let layer = browser.contentView?.layer {
            layer.animateAlpha(from: 1, to: 0, duration: 0.2, removeOnCompletion: false, completion: { _ in finish() })
        } else {
            finish()
        }
    }

    deinit {
        session.teardown()
    }
}

enum WebappBrowserLoomLibrary {
    struct Capabilities {
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let layers: LoomHostedLayerFactory
        let images: LoomPeerAvatars
    }

    static func make(context: any AccountContextProtocol, session: WebappBrowserSession) -> Capabilities {
        let libraries = LoomLibraries([LoomTelegramLibraries.webBrowser])
        libraries.implementSource("webBrowser.state") { _, _, update in
            session.start()
            let disposable = session.recordSignal.start(next: { value in
                update(value)
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("webBrowser.selectTab") { args, _ in
            session.selectTab(id: args[0].text)
        }
        libraries.implementAction("webBrowser.selectIndex") { args, _ in
            if let index = args[0].asInt {
                session.selectAtIndex(index)
            }
        }
        libraries.implementAction("webBrowser.back") { args, _ in
            session.backPressed(id: args[0].text)
        }
        libraries.implementAction("webBrowser.reload") { _, _ in
            session.reloadSelected()
        }
        libraries.implementAction("webBrowser.closeTab") { args, _ in
            session.performCloseTab(id: args[0].text)
        }
        libraries.implementAction("webBrowser.closeAll") { _, _ in
            BrowserStateContext.get(context).closeAll()
        }
        libraries.implementAction("webBrowser.moreMenu") { args, call in
            session.showMoreMenu(anchor: args[0].text, call: call)
        }
        libraries.implementAction("webBrowser.tabMenu") { args, call in
            session.showTabMenu(id: args[0].text, call: call)
        }
        return Capabilities(
            libraries: libraries,
            media: { [weak session] element, changed in
                session?.makeMedia(element, changed: changed)
            },
            layers: { [weak session] element in
                session?.hostedLayer(element)
            },
            images: session.images
        )
    }
}

final class WebappBrowserSession {
    private let findHandlerOwner = NSObject()
    private struct Snapshot: Equatable {
        var tabs: [BrowserTabData] = []
        var fullscreen: Bool = false
        var shakeId: String = ""
        var shakeSeq: Int = 0
        var themeVersion: Int = 0
        var pageReadyIds: Set<String> = []
        var faviconVersion: Int = 0

        var selected: BrowserTabData? {
            return tabs.first(where: { $0.selected })
        }

        func withNewTab(_ data: BrowserTabData.Data, unique: BrowserTabData.Unique, external: WebpageModalState?) -> (Snapshot, BrowserTabData?) {
            var next = self
            for i in 0 ..< next.tabs.count {
                next.tabs[i].selected = false
            }
            let inserted: BrowserTabData?
            if let index = next.tabs.firstIndex(where: { $0.unique == unique }) {
                next.tabs[index].selected = true
                inserted = nil
            } else {
                var tab = BrowserTabData(index: next.tabs.count, unique: unique, data: data, selected: true)
                tab.external = external
                inserted = tab
                next.tabs.append(tab)
            }
            return (next, inserted)
        }

        func selecting(_ unique: BrowserTabData.Unique) -> Snapshot {
            var next = self
            for i in 0 ..< next.tabs.count {
                next.tabs[i].selected = next.tabs[i].unique == unique
            }
            return next
        }

        func selecting(index: Int) -> Snapshot {
            var next = self
            if index >= 0 && index < next.tabs.count {
                for i in 0 ..< next.tabs.count {
                    next.tabs[i].selected = i == index
                }
            }
            return next
        }

        func settingLoading(_ unique: BrowserTabData.Unique, _ loadingState: BrowserTabData.LoadingState) -> Snapshot {
            var next = self
            if let index = next.tabs.firstIndex(where: { $0.unique == unique }) {
                next.tabs[index].loadingState = loadingState
            }
            return next
        }

        func settingExternal(_ unique: BrowserTabData.Unique, _ external: WebpageModalState) -> Snapshot {
            var next = self
            if let index = next.tabs.firstIndex(where: { $0.unique == unique }) {
                let faviconChanged = next.tabs[index].external?.favicon !== external.favicon
                next.tabs[index].external = external
                if faviconChanged {
                    next.faviconVersion += 1
                }
            }
            return next
        }

        func closing(_ unique: BrowserTabData.Unique, id: String) -> Snapshot {
            var next = self
            if let index = next.tabs.firstIndex(where: { $0.unique == unique }) {
                next.tabs.remove(at: index)
                let selectedIndex = index == next.tabs.count ? next.tabs.count - 1 : index
                for i in 0 ..< next.tabs.count {
                    next.tabs[i].index = i
                    next.tabs[i].selected = selectedIndex == i
                }
            }
            next.pageReadyIds.remove(id)
            return next
        }
    }

    let context: any AccountContextProtocol
    let images: LoomPeerAvatars
    private var lottieSurfaces: [String: WebappBrowserLottieSlot] = [:]
    private let siteImages: WebappBrowserSiteImages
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
    private var uniqueById: [String: BrowserTabData.Unique] = [:]
    private var idByUnique: [BrowserTabData.Unique: String] = [:]
    private var nextTabKey: Int = 1

    var publicState: Signal<[BrowserTabData], NoError> {
        return statePromise.get() |> map { $0.tabs }
    }

    var recordSignal: Signal<Value, NoError> {
        return statePromise.get() |> deliverOnMainQueue |> map { [weak self] snapshot in
            guard let self else {
                return .record(["fullscreen": .bool(false), "shakeId": .string(""), "shakeSeq": .int(0), "tabs": .list([])])
            }
            return self.makeRecord(snapshot)
        }
    }

    init(context: any AccountContextProtocol, window: WebappBrowser?, initialTab: BrowserTabData.Data?, initialUniqueId: BrowserTabData.Unique?, initialAnalyticsOrigin: BrowserAnalyticsOrigin?) {
        self.context = context
        self.window = window
        self.initialTab = initialTab
        self.initialUniqueId = initialUniqueId
        self.initialAnalyticsOrigin = initialAnalyticsOrigin
        let siteImages = WebappBrowserSiteImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        self.siteImages = siteImages
        self.images = LoomPeerAvatars(account: context.account, fallback: siteImages, placeholderFont: { _ in .avatar(8) })
    }

    deinit {
        actionsDisposable.dispose()
        window?.removeAllHandlers(for: findHandlerOwner)
    }

    func attach(owner: WebappBrowserController, screen: LoomScreenController) {
        self.owner = owner
        self.screen = screen
        window?.removeAllHandlers(for: findHandlerOwner)
        window?.findAction = { [weak self] action in
            guard let self, let selected = self.stateValue.with({ $0.selected }), let entry = self.pages[selected.unique] else { return false }
            return entry.findHost?.performFind(action) ?? entry.page?.performPageFind(action) ?? false
        }
        for key in [KeyboardKey.F, .G] {
            window?.set(handler: { [weak self] event in
                guard let action = browserFindAction(character: event.charactersIgnoringModifiers, modifiers: event.modifierFlags) else { return .invokeNext }
                return self?.window?.performPageFindAction(action) == true ? .invoked : .invokeNext
            }, with: findHandlerOwner, for: key, priority: .modal)
        }
        window?.set(escape: { [weak self] event in
            guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                  (self?.window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return .invokeNext }
            return self?.window?.performPageFindAction(.hideFindInterface) == true ? .invoked : .invokeNext
        }, with: findHandlerOwner, priority: .modal)
    }

    func start() {
        guard !started else { return }
        started = true
        WKWebsiteDataStore.default().removeData(ofTypes: [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache], modifiedSince: Date(timeIntervalSince1970: 0), completionHandler: {})

        actionsDisposable.add((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] appearance in
            guard let self else { return }
            for page in self.pages.values {
                page.updateLocalizationAndTheme(theme: appearance.presentation)
            }
            self.updateState { current in
                var current = current
                current.themeVersion += 1
                return current
            }
        }))

        if let initialTab {
            insertTab(initialTab, inheritedOrigin: initialAnalyticsOrigin, uniqueId: initialUniqueId)
            self.initialTab = nil
            self.initialUniqueId = nil
            self.initialAnalyticsOrigin = nil
        }
    }

    func teardown() {
        window?.removeAllHandlers(for: findHandlerOwner)
        window?.findAction = nil
        actionsDisposable.dispose()
        for page in pages.values {
            page.dispose()
        }
        pages.removeAll()
    }

    func cancelAllPendingPageActions() {
        for page in Array(pages.values) {
            page.cancelPendingPageActions()
        }
    }

    private func updateState(_ f: (Snapshot) -> Snapshot) {
        let updated = stateValue.modify(f)
        statePromise.set(updated)
        if let selected = updated.selected {
            window?.setAccessibilityTitle(selected.titleText)
            if let entry = pages[selected.unique] {
                screen?.analyticsContext = entry.analyticsOrigin.context
            }
        } else {
            screen?.analyticsContext = Analytics.shared.privacyContext(peerId: context.peerId)
        }
    }

    private func tabId(for unique: BrowserTabData.Unique) -> String {
        if let existing = idByUnique[unique] {
            return existing
        }
        let id = "t\(nextTabKey)"
        nextTabKey += 1
        idByUnique[unique] = id
        uniqueById[id] = unique
        return id
    }

    func addConfirmed(_ tab: BrowserTabData.Data, uniqueId: BrowserTabData.Unique?, analyticsContext: AnalyticsContext?) {
        guard LockdownMode.effectiveRule(for: tab.lockdownCategory, scope: tab.lockdownScope) != .never else {
            let information = tab.lockdownCategory == .miniApps ? L.lockdown.blockedMiniApps : L.lockdown.blockedLinks
            showModalText(for: window ?? context.window, text: information)
            return
        }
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
        guard LockdownMode.effectiveRule(for: data.lockdownCategory, scope: data.lockdownScope) != .never else {
            let information = data.lockdownCategory == .miniApps ? L.lockdown.blockedMiniApps : L.lockdown.blockedLinks
            showModalText(for: window ?? context.window, text: information)
            return
        }
        let currentOrigin = stateValue.with { $0.selected }.flatMap { pages[$0.unique]?.analyticsOrigin }
        let origin = BrowserAnalyticsOrigin(account: context, data: data, inherited: (inheritedOrigin ?? currentOrigin)?.context)
        let unique = uniqueId ?? data.newUniqueId

        origin.perform {
            guard LockdownMode.effectiveRule(for: data.lockdownCategory, scope: data.lockdownScope) != .never else {
                let information = data.lockdownCategory == .miniApps ? L.lockdown.blockedMiniApps : L.lockdown.blockedLinks
                showModalText(for: window ?? context.window, text: information)
                return
            }

            let state = stateValue.with { $0 }
            let selectedId = state.selected?.unique
            let (nextState, insertedData) = state.withNewTab(data, unique: unique, external: BrowserStateContext.get(context).getExternal(unique))

            if let insertedData {
                let id = tabId(for: unique)
                let entry = WebappBrowserPageEntry(data: insertedData, id: id, context: context, session: self, analyticsOrigin: origin)
                pages[unique] = entry
                updateState { _ in nextState }
                BrowserStateContext.get(context).add(.init(tabdata: insertedData))
                entry.startLoading()
            } else {
                pages[unique]?.inheritAnalyticsOrigin(origin)
                let added = pages[unique]?.add(data) ?? false
                if selectedId == unique, !added {
                    let id = tabId(for: unique)
                    updateState { current in
                        var current = current
                        current.shakeId = id
                        current.shakeSeq += 1
                        return current
                    }
                } else {
                    updateState { _ in nextState.selecting(unique) }
                }
            }
        }
    }

    func select(_ unique: BrowserTabData.Unique) {
        updateState { $0.selecting(unique) }
    }

    func selectTab(id: String) {
        guard let unique = uniqueById[id] else { return }
        select(unique)
    }

    func selectAtIndex(_ index: Int) {
        updateState { $0.selecting(index: index) }
    }

    func setFullscreen(_ value: Bool) {
        updateState { current in
            var current = current
            current.fullscreen = value
            return current
        }
        if let unique = stateValue.with({ $0.selected?.unique }) {
            pages[unique]?.fullscreenChanged(value)
        }
    }

    func setLoadingState(_ unique: BrowserTabData.Unique, _ state: BrowserTabData.LoadingState) {
        updateState { $0.settingLoading(unique, state) }
    }

    func setExternalState(_ unique: BrowserTabData.Unique, _ external: WebpageModalState) {
        updateState { $0.settingExternal(unique, external) }
        BrowserStateContext.get(context).setExternalState(unique, external: external)
    }

    func markPageReady(_ unique: BrowserTabData.Unique, id: String) {
        updateState { current in
            var current = current
            current.pageReadyIds.insert(id)
            return current
        }
    }

    func externalState(for unique: BrowserTabData.Unique) -> WebpageModalState? {
        return stateValue.with { $0.tabs.first(where: { $0.unique == unique })?.external }
    }

    func makeLinkManager(for unique: BrowserTabData.Unique) -> BrowserLinkManager {
        return BrowserLinkManager(context: context, window: window, unique: unique, session: self, analyticsOrigin: pages[unique]?.analyticsOrigin)
    }

    func backPressed(id: String) {
        guard let unique = uniqueById[id] else { return }
        pages[unique]?.backPressed()
    }

    func reloadSelected() {
        guard let unique = stateValue.with({ $0.selected?.unique }) else { return }
        pages[unique]?.reloadPage()
    }

    func requestCloseTab(_ unique: BrowserTabData.Unique?, checkConfirm: Bool) {
        let id = unique.flatMap { idByUnique[$0] } ?? ""
        if let screen, screen.handle("requestClose", [.string(id), .bool(checkConfirm)]) {
            return
        }
        performCloseTab(id: id)
    }

    func performCloseTab(id: String) {
        let unique: BrowserTabData.Unique?
        if id.isEmpty {
            unique = stateValue.with { $0.selected?.unique }
        } else {
            unique = uniqueById[id]
        }
        let data = stateValue.with { $0.tabs.first(where: { $0.unique == unique }) }
        guard owner?.markAsDeinit == false, let unique, let data, let entry = pages[unique] else {
            return
        }
        let origin = BrowserAnalyticsOrigin(account: context, data: data.data, inherited: entry.analyticsOrigin.context)
        let decision = BrowserDecision(origin: origin)
        decision.resolve { [weak self, weak entry] in
            guard let self, self.owner?.markAsDeinit == false, let entry, self.pages[unique] === entry,
                  self.stateValue.with({ $0.tabs.contains(where: { $0.unique == unique }) }) else {
                return
            }
            let count = self.stateValue.with { $0.tabs.count }
            if count == 1, let window = self.window, !hasModals(window) {
                if window.isFullScreen {
                    window.toggleFullScreen(nil)
                } else if BrowserStateContext.get(self.context).browser === self.owner {
                    BrowserStateContext.get(self.context).hide()
                }
            } else {
                entry.cancelPendingPageActions()
                let key = self.idByUnique[unique] ?? id
                self.updateState { $0.closing(unique, id: key) }
                self.pages.removeValue(forKey: unique)
                BrowserStateContext.get(self.context).cancelJoinChatOperation(uniqueId: unique)
            }
        }
    }

    func removeTab(_ unique: BrowserTabData.Unique) {
        guard owner?.markAsDeinit == false, let entry = pages[unique] else { return }
        entry.cancelPendingPageActions()
        let key = idByUnique[unique] ?? ""
        updateState { $0.closing(unique, id: key) }
        pages.removeValue(forKey: unique)
        if stateValue.with({ $0.tabs.isEmpty }), BrowserStateContext.get(context).browser === owner {
            BrowserStateContext.get(context).hide(close: true, cancelJoinOperations: false)
        }
    }

    private func tabContextMenuItems(for item: BrowserTabData) -> [ContextMenuItem] {
        let unique = item.unique
        let webpageItems = pages[unique]?.contextMenu()?.contextItems ?? []
        var items: [ContextMenuItem] = []
        if item.selected {
            items.append(contentsOf: webpageItems)
        }
        if window?.isFullScreen == false {
            items.append(ContextMenuItem(L.webApp.close, handler: { [weak self] in
                self?.requestCloseTab(unique, checkConfirm: true)
            }, itemImage: MenuAnimation.menu_clear_history.value))
        }
        return items
    }

    func showTabMenu(id: String, call: LoomCall) {
        guard let unique = uniqueById[id], let item = stateValue.with({ $0.tabs.first(where: { $0.unique == unique }) }),
              let view = call.origin as? LoomView else { return }
        let items = tabContextMenuItems(for: item)
        guard !items.isEmpty else { return }
        view.showMenu(items)
    }

    func showMoreMenu(anchor: String, call: LoomCall) {
        guard let view = call.origin as? LoomView, let window = view.window else { return }
        let event = moreMenuEvent(anchor: anchor, view: view, window: window)
        guard let event else { return }
        let anchorView = view.interactionView(id: anchor) ?? view
        let signal = BrowserStateContext.get(context).fullState() |> take(1) |> deliverOnMainQueue
        actionsDisposable.add(signal.startStrict(next: { [weak self, weak anchorView] webapps in
            guard let self, let anchorView else { return }
            let menu = ContextMenu(betterInside: true)
            let appItem: (BrowserStateContext.FullState.Recommended) -> ContextMenuItem? = { webapp in
                guard let user = webapp.peer._asPeer() as? TelegramUser else { return nil }
                let afterNameBadge = generateContextMenuSubsCount(user.subscriberCount)
                let data = BrowserTabData.Data.mainapp(bot: webapp.peer, source: .generic)
                return AppActions.perform(.browserMakeRecommendedAppItem, self.context, (user, afterNameBadge, {
                    BrowserStateContext.get(self.context).open(tab: data)
                })) ?? nil
            }

            let submenu = ContextMenu(betterInside: true)
            for webapp in webapps.recentUsedApps {
                if let item = appItem(webapp) {
                    submenu.addItem(item)
                }
            }
            if !submenu.items.isEmpty && !webapps.recommended.isEmpty {
                submenu.addItem(ContextSeparatorItem())
            }
            for webapp in webapps.recommended {
                if let item = appItem(webapp) {
                    submenu.addItem(item)
                }
            }

            if let selected = self.stateValue.with({ $0.selected }) {
                for menuItem in self.tabContextMenuItems(for: selected) {
                    menu.addItem(menuItem)
                }
            }

            if !submenu.items.isEmpty {
                menu.addItem(ContextSeparatorItem())
                let item = ContextMenuItem(L.chatList.appsPopular, itemImage: MenuAnimation.menu_apps.value)
                item.submenu = submenu
                menu.addItem(item)
            }

            if !menu.items.isEmpty, self.stateValue.with({ $0.tabs.count > 1 }) {
                menu.addItem(ContextMenuItem(L.chatList.appsCloseAll, handler: {
                    BrowserStateContext.get(self.context).hide()
                }, itemMode: .destruct, itemImage: MenuAnimation.menu_close_multiple.value))
            }

            if !menu.items.isEmpty {
                AppMenu.show(menu: menu, event: event, for: anchorView)
            }
        }))
    }

    private func moreMenuEvent(anchor: String, view: LoomView, window: NSWindow) -> NSEvent? {
        if let event = view.menuEvent { return event }
        if let current = NSApp.currentEvent, current.window === window,
           current.type == .leftMouseDown || current.type == .leftMouseUp || current.type == .rightMouseDown {
            return current
        }
        let point: NSPoint
        if let element = view.element(id: anchor) {
            let rect = view.rect(of: element)
            point = view.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        } else {
            point = view.convert(NSPoint(x: view.bounds.maxX - 25, y: 25), to: nil)
        }
        return NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    func pageEntry(for id: String) -> WebappBrowserPageEntry? {
        guard let unique = uniqueById[id] else { return nil }
        return pages[unique]
    }

    func makeMedia(_ element: Element, changed: @escaping (Value) -> Void) -> LoomNativeControl? {
        let source = element.style.image
        if source.hasPrefix("webBrowser:content:") {
            return WebappBrowserPageControl(session: self)
        }
        return nil
    }

    func hostedLayer(_ element: Element) -> LoomHostedLayer? {
        let source = element.style.image
        let kind: WebappBrowserLottieSurface.Kind
        let prefix: String
        if source.hasPrefix("webBrowser:backClose:") {
            kind = .backClose
            prefix = "backClose"
        } else if source.hasPrefix("webBrowser:more:") {
            kind = .more
            prefix = "more"
        } else {
            return nil
        }
        var anchor = element.parent
        while let candidate = anchor, candidate.style.id.isEmpty {
            anchor = candidate.parent
        }
        let slot = prefix + ":" + (anchor?.style.id ?? "")
        if let existing = lottieSurfaces[slot]?.surface {
            return WebappBrowserLottieLayer(surface: existing)
        }
        lottieSurfaces = lottieSurfaces.filter { $0.value.surface != nil }
        let surface = WebappBrowserLottieSurface(kind: kind)
        lottieSurfaces[slot] = WebappBrowserLottieSlot(surface)
        return WebappBrowserLottieLayer(surface: surface)
    }

    private func makeRecord(_ snapshot: Snapshot) -> Value {
        let peers = snapshot.tabs.compactMap { $0.peer?._asPeer() }
        if !peers.isEmpty {
            images.update(peers)
        }
        let tabValues: [Value] = snapshot.tabs.map { tab in
            let id = tabId(for: tab.unique)
            let peer = tab.peer?._asPeer()
            let siteIcon: String
            if tab.external?.isSite == true {
                let key = "browserSite:\(id):\(tab.selected ? 1 : 0):\(snapshot.themeVersion):\(snapshot.faviconVersion)"
                let color = tab.selected ? theme.colors.listBackground : theme.colors.background
                let image: NSImage
                if case .instantView = tab.unique {
                    image = generateContextMenuInstantView(color: color)
                } else if let favicon = tab.external?.favicon {
                    image = favicon
                } else {
                    image = generateContextMenuUrl(color: color, state: tab.external)
                }
                siteImages.set(key: key, image: image)
                siteIcon = key
            } else {
                siteIcon = ""
            }

            let page = tab.external
            let loadingState: String
            switch tab.loadingState {
            case .none: loadingState = "none"
            case .loading: loadingState = "loading"
            case .error: loadingState = "error"
            }
            return .record([
                "id": .string(id),
                "selected": .bool(tab.selected),
                "origin": Self.originRecord(tab.data),
                "pageTitle": page?.title.map(Value.string) ?? .null,
                "subtitle": page?.subtitle.map(Value.string) ?? .null,
                "pageURL": Self.urlRecord(page?.url),
                "peer": peer.map(Self.peerRecord) ?? .null,
                "siteIcon": .string(siteIcon),
                "loadingState": .string(loadingState),
                "pageLoading": .bool(page?.isLoading == true),
                "pageError": .bool(page?.error != nil),
                "pageReady": .bool(snapshot.pageReadyIds.contains(id)),
                "isBackButton": .bool(page?.isBackButton == true),
                "needConfirmation": .bool(page?.needConfirmation == true),
                "backgroundColor": page?.backgroundColor.flatMap(Self.colorComponents) ?? .null,
            ])
        }

        return .record([
            "fullscreen": .bool(snapshot.fullscreen),
            "shakeId": .string(snapshot.shakeId),
            "shakeSeq": .int(snapshot.shakeSeq),
            "tabs": .list(tabValues),
        ])
    }

    private static func originRecord(_ data: BrowserTabData.Data) -> Value {
        switch data {
        case let .mainapp(peer, _), let .simple(peer, _, _, _), let .webapp(peer, _, _, _, _, _, _, _):
            return ["kind": "bot", "title": .string(peer._asPeer().displayTitle)]
        case let .straight(_, _, title, _):
            return ["kind": "straight", "title": .string(title)]
        case let .tonsite(url):
            let host = URL(string: url).map { $0.host ?? "" }
            return ["kind": "tonsite", "url": .string(url), "host": host.map(Value.string) ?? .null]
        case .instantView:
            return ["kind": "instantView"]
        case .game:
            return ["kind": "game"]
        }
    }

    private static func urlRecord(_ raw: String?) -> Value {
        guard let raw, let url = URL(string: raw), let parts = urlWithoutScheme(from: url) else { return .null }
        guard let match = parts.url.range(of: parts.host) else {
            return ["host": .string(parts.host), "text": .string(parts.url)]
        }
        return [
            "host": .string(parts.host),
            "prefix": .string(String(parts.url[..<match.lowerBound])),
            "suffix": .string(String(parts.url[match.upperBound...])),
        ]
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

    private static func colorComponents(_ color: NSColor) -> Value? {
        guard let srgb = color.usingColorSpace(.sRGB) else { return nil }
        return [
            .double(Double(srgb.redComponent)), .double(Double(srgb.greenComponent)),
            .double(Double(srgb.blueComponent)), .double(Double(srgb.alphaComponent)),
        ]
    }
}

final class WebappBrowserPageEntry {
    private let data: BrowserTabData
    private let id: String
    private let context: any AccountContextProtocol
    private weak var session: WebappBrowserSession?
    private(set) var controller: ViewController?
    fileprivate var page: BrowserPage?
    fileprivate weak var findHost: WebappBrowserPageHostView?
    private let disposable = MetaDisposable()
    private let externalStateDisposable = MetaDisposable()
    private var appeared: Bool = false

    let analyticsOrigin: BrowserAnalyticsOrigin

    init(data: BrowserTabData, id: String, context: any AccountContextProtocol, session: WebappBrowserSession, analyticsOrigin: BrowserAnalyticsOrigin) {
        self.data = data
        self.id = id
        self.context = context
        self.session = session
        self.analyticsOrigin = analyticsOrigin
    }

    deinit {
        disposable.dispose()
        externalStateDisposable.dispose()
    }

    func dispose() {
        disposable.dispose()
        externalStateDisposable.dispose()
    }

    func inheritAnalyticsOrigin(_ origin: BrowserAnalyticsOrigin) {
        analyticsOrigin.inherit(origin)
        if let controller {
            analyticsOrigin.bind(controller)
        }
    }

    func contextMenu() -> ContextMenu? {
        return page?.contextMenu()
    }

    func backPressed() {
        page?.backButtonPressed()
    }

    func reloadPage() {
        page?.reloadPage()
    }

    func add(_ tab: BrowserTabData.Data) -> Bool {
        return analyticsOrigin.perform { page?.add(tab) ?? false }
    }

    func cancelPendingPageActions() {
        analyticsOrigin.perform { page?.cancelPendingPageActions() }
    }

    func fullscreenChanged(_ isFullscreen: Bool) {
        page?.fullscreenChanged(isFullscreen)
    }

    func updateLocalizationAndTheme(theme: PresentationTheme) {
        controller?.updateLocalizationAndTheme(theme: theme)
        findHost?.pageFindBar?.updateLocalizationAndTheme(theme: theme)
    }

    func willAppear(_ animated: Bool) {
        appeared = true
        controller?.viewWillAppear(animated)
    }

    func didAppear(_ animated: Bool) {
        controller?.viewDidAppear(animated)
    }

    func willDisappear(_ animated: Bool) {
        appeared = false
        controller?.viewWillDisappear(animated)
    }

    func didDisappear(_ animated: Bool) {
        controller?.viewDidDisappear(animated)
    }

    func startLoading() {
        let presentation = analyticsOrigin.context.beginPresentation()
        defer { presentation.end() }
        guard let session else { return }

        session.setLoadingState(data.unique, .loading)

        switch data.data {
        case let .tonsite(url):
            if let page = WebsitePage(context: context, url: url, browser: session.makeLinkManager(for: data.unique)) {
                set(page.controller, page: page.page)
                session.setLoadingState(data.unique, .none)
            } else {
                session.setLoadingState(data.unique, .error(.generic))
            }
        case let .instantView(url, webPage, anchor):
            if let controller = AppActions.perform(.browserMakeInstantViewPage, context, (webPage, url, anchor, session.makeLinkManager(for: data.unique))) ?? nil {
                set(controller)
                session.setLoadingState(data.unique, .none)
            } else {
                session.setLoadingState(data.unique, .error(.generic))
            }
        case let .game(url, _, messageId):
            if let page = WebGamePage(context: context, messageId: messageId, gameUrl: url, browser: session.makeLinkManager(for: data.unique)) {
                set(page.controller, page: page.page)
                session.setLoadingState(data.unique, .none)
            } else {
                session.setLoadingState(data.unique, .error(.generic))
            }
        case .mainapp, .simple, .straight, .webapp:
            let signal = makeWebViewController(context: context, data: data.data, unique: data.unique, analyticsOrigin: analyticsOrigin, makeLinkManager: { [weak session] unique in
                session?.makeLinkManager(for: unique)
            }) |> deliverOnMainQueue
            disposable.set(analyticsOrigin.preserving(signal).startStrict(next: { [weak self] result in
                guard let self else { return }
                self.set(result.controller, page: result.page)
                self.session?.setLoadingState(self.data.unique, .none)
            }, error: { [weak self] error in
                guard let self else { return }
                self.session?.setLoadingState(self.data.unique, .error(error))
            }))
        }
    }

    private func set(_ controller: ViewController & BrowserPage) {
        self.set(controller, page: controller)
    }

    private func set(_ controller: ViewController, page: BrowserPage) {
        analyticsOrigin.bind(controller)
        self.controller = controller
        self.page = page
        if appeared {
            controller.viewWillAppear(true)
            controller.viewDidAppear(true)
        }
        externalStateDisposable.set(analyticsOrigin.preserving(page.externalState).startStrict(next: { [weak self] state in
            guard let self else { return }
            self.session?.setExternalState(self.data.unique, state)
        }))
        session?.markPageReady(data.unique, id: id)
    }
}

private func makeWebViewController(context: any AccountContextProtocol, data: BrowserTabData.Data, unique: BrowserTabData.Unique, analyticsOrigin: BrowserAnalyticsOrigin, makeLinkManager: @escaping (BrowserTabData.Unique) -> BrowserLinkManager?) -> Signal<WebpageModalPage, RequestWebViewError> {
    guard let bot = data.peer?._asPeer() else {
        return .fail(.generic)
    }

    let canBeAttach = bot.botInfo?.flags.contains(.canBeAddedToAttachMenu) ?? false

    return Signal { subscriber in
        let signal: Signal<(String, WebpageModalRequestData), RequestWebViewError>
        let themeParams = generateWebAppThemeParams(theme)
        switch data {
        case let .mainapp(_, source):
            signal = context.engine.messages.requestMainWebView(peerId: context.peerId, botId: bot.id, source: source, themeParams: themeParams, compact: false, fullscreen: false) |> map {
                return ($0.url, .simple(url: $0.url, botdata: .init(queryId: $0.queryId, bot: bot, peerId: nil, buttonText: "", keepAliveSignal: $0.keepAliveSignal, sameOrigin: $0.flags.contains(.sameOrigin)), source: source))
            }
        case .webapp(_, let peerId, let buttonText, let url, let payload, let threadId, let replyTo, let fromMenu):
            signal = context.engine.messages.requestWebView(peerId: peerId, botId: bot.id, url: url, payload: payload, themeParams: themeParams, fromMenu: fromMenu, replyToMessageId: replyTo, threadId: threadId) |> map {
                return ($0.url, .normal(url: $0.url, botdata: .init(queryId: $0.queryId, bot: bot, peerId: peerId, buttonText: buttonText, keepAliveSignal: $0.keepAliveSignal, sameOrigin: $0.flags.contains(.sameOrigin))))
            }
        case let .simple(_, url, buttonText, source):
            signal = context.engine.messages.requestSimpleWebView(botId: bot.id, url: url, source: source, themeParams: themeParams) |> map {
                return ($0.url, .simple(url: $0.url, botdata: .init(queryId: $0.queryId, bot: bot, peerId: nil, buttonText: buttonText, keepAliveSignal: $0.keepAliveSignal, sameOrigin: $0.flags.contains(.sameOrigin)), source: source))
            }
        case let .straight(_, peerId, _, result):
            signal = .single((result.url, .normal(url: result.url, botdata: .init(queryId: result.queryId, bot: bot, peerId: peerId, buttonText: "", keepAliveSignal: result.keepAliveSignal, sameOrigin: result.flags.contains(.sameOrigin)))))
        case .tonsite, .instantView, .game:
            signal = .fail(.generic)
        }

        let attach: Signal<AttachMenuBot?, RequestWebViewError>
        if canBeAttach {
            attach = context.engine.messages.getAttachMenuBot(botId: bot.id, cached: true) |> map(Optional.init) |> mapError { _ in .generic }
        } else {
            attach = .single(nil)
        }

        let settings: Signal<BotAppSettings?, RequestWebViewError> = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.BotAppSettings(id: bot.id)) |> deliverOnMainQueue |> castError(RequestWebViewError.self)

        let disposable = analyticsOrigin.preserving(combineLatest(signal, attach, settings)).start(next: { values in
            let url = values.0.0
            let requestData = values.0.1
            let attach = values.1
            let settings = values.2

            var thumbFile: TelegramMediaFile = MenuAnimation.menu_folder_bot.file
            let hasSettings = attach?.flags.contains(.hasSettings) ?? false
            if canBeAttach, let attach {
                if let file = attach.icons[.macOSAnimated] {
                    thumbFile = file
                } else {
                    thumbFile = MenuAnimation.menu_folder_bot.file
                }
            }
            if let entry = analyticsMiniAppEntry(data) {
                Analytics.shared.send(AnalyticsEvents.botMiniAppOpen(entry: entry))
            }
            guard let page = WebpageBrowserPage(context: context, url: url, title: bot.displayTitle, requestData: requestData, thumbFile: thumbFile, fromMenu: true, hasSettings: hasSettings, browser: makeLinkManager(unique), settings: settings) else {
                subscriber.putError(.generic)
                return
            }
            analyticsOrigin.bind(page.controller)
            subscriber.putNext(page)
            subscriber.putCompletion()
        }, error: { error in
            subscriber.putError(error)
        })
        return disposable
    }
}

private func analyticsMiniAppEntry(_ data: BrowserTabData.Data) -> AnalyticsEvents.BotMiniAppOpenEntry? {
    switch data {
    case let .mainapp(_, source):
        if case .inline = source {
            return .link
        }
        return .mainApp
    case let .webapp(_, _, buttonText, _, _, _, _, fromMenu):
        if fromMenu {
            return .menuButton
        }
        return buttonText.isEmpty ? .attach : .inlineButton
    case let .simple(_, _, _, source):
        if case .settings = source {
            return .sideMenu
        }
        return .inlineButton
    case .straight:
        return .link
    case .tonsite, .instantView, .game:
        return nil
    }
}

private final class WebappBrowserSiteImages: LoomImageSource {
    private let fallback: LoomImageSource?
    private var cache: [String: CGImage] = [:]

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func set(key: String, image: NSImage) {
        if cache.count > 64 {
            cache.removeAll(keepingCapacity: true)
        }
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            cache[key] = cg
        }
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("browserSite:") || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix("browserSite:") && fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix("browserSite:") else {
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }
        update(cache[name], false)
        return nil
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard !name.hasPrefix("browserSite:") else {
            return loadImage(name, size: size, scale: scale, update: update)
        }
        return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
    }
}

private final class WebappBrowserPageHostView: NSView, BrowserPageFindContainer {
    let pageFind = BrowserPageFind()
    weak var page: (any BrowserPage)?
    weak var pageView: NSView?
    var pageFindBar: PageFindBarView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let pageFindBar { addSubview(pageFindBar) }
            needsLayout = true
        }
    }
    var findBarView: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let findBarView {
                findBarView.isHidden = !isFindBarVisible
                addSubview(findBarView)
            }
            needsLayout = true
        }
    }
    var isFindBarVisible = false {
        didSet {
            findBarView?.isHidden = !isFindBarVisible
            needsLayout = true
        }
    }
    var contentView: NSView? { pageView }
    func findBarViewDidChangeHeight() { needsLayout = true }
    override var isFlipped: Bool { true }

    func performFind(_ action: NSTextFinder.Action) -> Bool {
        if let webView = page?.findWebView {
            pageFind.attach(webView: webView, container: self)
            return pageFind.perform(action)
        }
        return page?.performPageFind(action) ?? false
    }

    @objc func performFindPanelAction(_ sender: Any?) {
        guard let item = sender as? NSMenuItem, item.tag >= 0, let action = NSTextFinder.Action(rawValue: UInt(item.tag)) else { return }
        _ = performFind(action)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let action = browserFindAction(character: event.charactersIgnoringModifiers, modifiers: event.modifierFlags), performFind(action) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func layout() {
        super.layout()
        let bar: NSView? = pageFindBar ?? (isFindBarVisible ? findBarView : nil)
        let height = min(bounds.height, bar?.frame.height ?? 0)
        bar?.frame = NSRect(x: 0, y: 0, width: bounds.width, height: height)
        pageView?.frame = browserFindContentFrame(bounds: bounds, findBarHeight: height, visible: bar != nil)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private final class WebappBrowserPageControl: LoomNativeControl {
    private let hostView = WebappBrowserPageHostView(frame: .zero)
    private weak var session: WebappBrowserSession?
    private weak var currentEntry: WebappBrowserPageEntry?
    private weak var currentPageView: NSView?

    var view: NSView { hostView }

    init(session: WebappBrowserSession) {
        self.session = session
    }

    deinit {
        _ = hostView.pageFind.dismiss(restoreFocus: false)
        _ = currentEntry?.page?.dismissPageFind()
        currentEntry?.findHost = nil
        currentEntry?.willDisappear(false)
        currentPageView?.removeFromSuperview()
        currentEntry?.didDisappear(false)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let parts = element.style.image.split(separator: ":")
        guard parts.count >= 3 else { return }
        let entry = session?.pageEntry(for: String(parts[2]))
        guard entry !== currentEntry || entry?.controller?.view !== currentPageView else { return }

        let previousEntry = currentEntry
        let previousView = currentPageView

        _ = hostView.pageFind.dismiss(restoreFocus: false)
        _ = previousEntry?.page?.dismissPageFind()
        hostView.page = entry?.page
        previousEntry?.findHost = nil
        previousEntry?.willDisappear(animated)
        if let entry, let controller = entry.controller {
            controller._frameRect = hostView.bounds
            entry.willAppear(animated)
            let nextView = controller.view
            nextView.frame = hostView.bounds
            nextView.autoresizingMask = [.width, .height]
            if let previousView, previousView !== nextView {
                previousView.removeFromSuperview()
            }
            if nextView.superview !== hostView {
                hostView.addSubview(nextView)
            }
            if animated {
                nextView.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
            entry.didAppear(animated)
            currentEntry = entry
            currentPageView = nextView
            hostView.pageView = nextView
            hostView.needsLayout = true
            entry.findHost = hostView
        } else {
            previousView?.removeFromSuperview()
            currentEntry = nil
            currentPageView = nil
            hostView.pageView = nil
        }
        previousEntry?.didDisappear(animated)
    }
}

private final class WebappBrowserLottieSurface {
    enum Kind {
        case backClose
        case more
    }

    let layer = CALayer()
    private let kind: Kind
    private var context: AnimationPlayerContext?
    private var generation = 0
    private var value = ""
    private var color: NSColor?
    private var size = CGSize.zero
    private var scale = 0
    private var restAnimation: LottieAnimation?

    init(kind: Kind) {
        self.kind = kind
        layer.contentsGravity = .resize
        layer.actions = ["contents": NSNull()]
    }

    func apply(source: String, color: NSColor, size: CGSize, scale: CGFloat) {
        guard size.width > 0, size.height > 0 else { return }
        let parts = source.split(separator: ":")
        let next = parts.count >= 3 ? String(parts[2]) : ""
        let backing = max(1, Int(scale))
        let restyled = self.color != color || self.size != size || self.scale != backing
        let changed = next != value
        let first = value.isEmpty
        self.color = color
        self.size = size
        self.scale = backing
        layer.contentsScale = CGFloat(backing)
        switch kind {
        case .backClose:
            guard changed || restyled else { return }
            let animation: LocalAnimatedSticker = next == "back" ? .browser_close_to_back : .browser_back_to_close
            guard let data = animation.data else { return }
            let animates = !first && !restyled
            let policy: LottiePlayPolicy = animates ? .toEnd(from: 0) : .toEnd(from: .max)
            start(LottieAnimation(compressed: data, key: .init(key: .bundle(animation.rawValue), size: size, backingScale: backing), cachePurpose: .none, playPolicy: policy, maximumFps: 60, colors: [.init(keyPath: "", color: color)], runOnQueue: .mainQueue()))
        case .more:
            if restyled, let data = LocalAnimatedSticker.browser_more.data {
                let built = LottieAnimation(compressed: data, key: .init(key: .bundle(LocalAnimatedSticker.browser_more.rawValue), size: size, backingScale: backing), cachePurpose: .none, playPolicy: .toEnd(from: .max), maximumFps: 60, colors: [.init(keyPath: "", color: color)], runOnQueue: .mainQueue())
                restAnimation = built
                start(built)
            }
            if !first && changed, let rest = restAnimation {
                start(rest.withUpdatedPolicy(.onceEnd))
            }
        }
        value = next
    }

    private func start(_ animation: LottieAnimation) {
        generation &+= 1
        let current = generation
        context = AnimationPlayerContext(animation, displayFrame: { [weak self] frame, _ in
            let image = frame.image
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == current else { return }
                self.layer.contents = image
            }
        }, release: {}, updateState: { _ in })
    }
}

private final class WebappBrowserLottieLayer: LoomHostedLayer {
    private let surface: WebappBrowserLottieSurface

    init(surface: WebappBrowserLottieSurface) {
        self.surface = surface
    }

    var layer: CALayer { surface.layer }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let color = NSColor(cgColor: theme.color(element.style.foreground, default: "text")) ?? NSColor.labelColor
        surface.apply(source: element.style.image, color: color, size: size, scale: scale)
    }
}

private final class WebappBrowserLottieSlot {
    weak var surface: WebappBrowserLottieSurface?

    init(_ surface: WebappBrowserLottieSurface) {
        self.surface = surface
    }
}
