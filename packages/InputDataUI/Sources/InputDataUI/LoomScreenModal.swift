import Foundation
import LoomApp; import LoomCore
import LoomUI
@_exported import enum LoomNavigation.KeyHandlerResult
import PlatformServices; import Colors; import FoundationUtils
import SwiftSignalKit
import TelegramTheme
import AppAnalytics
open class LoomScreenModal: ModalPresentable {
    public var modal: LoomDocumentModal?
    public var analyticsContext: AnalyticsContext?
    public var onDeinit: (() -> Void)?
    var keptPages: [AnyObject] = []
    var isNotice = false
    public var analyticsScreen: AnalyticsScreen?
    public var agentScreen: LoomScreenReport { currentPage.agentScreen }
    public var modalFrame: NSRect
    private var contentFrame: NSRect = .zero
    private var loaded = false
    static let minimumWidth: CGFloat = 280
    public let screen: LoomScreenController
    var footerView: LoomView?
    private var installsCloseButton = false
    public var meta: LoomRecord { didSet { refresh() } }
    public var onAppear: ((LoomScreenModal) -> Void)?
    private(set) var pages: [LoomScreenController] = []
    private var pendingPage: LoomScreenController?
    private var pageReadiness: MetaDisposable?
    public var currentPage: LoomScreenController { pages.last ?? screen }
    open var usesActivePageChrome: Bool { meta["activePageChrome"]?.isTruthy == true }
    private var chromeScreen: LoomScreenController { usesActivePageChrome ? currentPage : screen }
    private var acceptsPages = true
    private var isDismissing = false
    private let appearanceDisposable = MetaDisposable()
    private var appliedAppearance: Appearance?
    public var presentation: TelegramPresentationTheme?
    public func installCloseButton() {
        installsCloseButton = true
        refresh()
    }
    private func refresh(theme: Bool = false, forced: Bool = false) {
        let presented = loaded && screen.view.window != nil
        lastContentHeight = currentPage.listHeight
        screen.holdsReady = true
        modal?.updateChrome(theme: theme, resizes: presented || loaded && isFixedSize, forced: forced, animated: presented)
        screen.holdsReady = false
    }
    open func viewWillAppear(_ animated: Bool) {
        if let container = screen.view.superview {
            for page in pages + [pendingPage].compactMap({ $0 }) where page.view.superview !== container { container.addSubview(page.view) }
        }
        acceptsPages = true
        if meta["single"]?.isTruthy == true, let id = screen.screenId, let window = modal?.window {
            for case let other as LoomScreenModal in LoomDocumentModal.presented.filter({ $0.presentingWindow === window }).compactMap(\.content) where other !== self && other.screen.screenId == id { other.modal?.close() }
        }
        if pages.isEmpty, meta["headerActive"]?.isTruthy == true { applyScrollHeaderState(headerIsActive(for: nil), animated: false) }
        currentPage.viewWillAppear(animated)
    }
    open func viewDidAppear(_ animated: Bool) {
        if canBecomeResponder, let window {
            if becomeFirstResponder() == true { window.refocus() }
            else { _ = window.makeFirstResponder(window.focusTarget) }
        }
        trackAppearance()
        currentPage.viewDidAppear(animated)
        applyScrollHeaderState(headerIsActive(for: currentPage), animated: false)
        refresh()
        guard let onAppear else { return }
        onAppear(self)
        DispatchQueue.main.async { [weak self] in if let self { self.onAppear?(self) } }
    }
    open func viewWillDisappear(_ animated: Bool) {
        acceptsPages = false
        cancelPendingPage()
        currentPage.viewWillDisappear(animated)
    }
    open func viewDidDisappear(_ animated: Bool) {
        untrackAppearance()
        currentPage.viewDidDisappear(animated)
        let removed = pages.reversed()
        pages.removeAll()
        for page in removed {
            page.view.removeFromSuperview()
            page.didRemovedFromStack()
        }
        screen.didRemovedFromStack()
    }
    open func becomeFirstResponder() -> Bool? { handleAllEvents ? currentPage.meta["autoFocus"] != .bool(false) : nil }
    open func firstResponder() -> LoomFocusTarget? { handleAllEvents ? currentPage.firstResponder() ?? screen.view : nil }
    open func returnKeyAction() -> KeyHandlerResult {
        guard pendingPage == nil else { return .invoked }
        return meta["returnKeyPassthrough"]?.isTruthy == true ? .rejected : currentPage.returnKeyAction()
    }
    public func handlePrimary(directInput: Bool = false) {
        if !usesActivePageChrome { screen.handle("primary", directInput: directInput) } else if pendingPage == nil { currentPage.handle("primary", directInput: directInput) }
    }
    open func escapeKeyAction() -> KeyHandlerResult {
        guard pendingPage != nil || !pages.isEmpty else { return screen.runKey("escape") ? .invoked : .rejected }
        if pendingPage == nil, let page = pages.last, Self.morphs(page) {
            if page.asksBeforeLeaving(then: { [weak self, weak page] in if let page, self?.pages.last === page { _ = self?.escapeKeyAction() } }) { return .invoked }
            if page.handle("close") { return .invoked }
        }
        if let page = pendingPage ?? pages.last { popLoomPage(page) }
        return .invoked
    }
    open func close(animationType: ModalAnimationCloseBehaviour = .common) {
        let page = chromeScreen
        if !isDismissing, !page.isFinishing {
            let edited = pages.last { $0.hasUnsavedInput } ?? screen
            if edited.asksBeforeLeaving(then: { [weak self] in self?.close(animationType: animationType) }) { return }
            if page.handle("close") { return }
        }
        page.platformView?.cancelScheduledActions()
        modal?.close(animationType: animationType)
    }
    public func closeDirectly(animationType: ModalAnimationCloseBehaviour = .common) {
        isDismissing = true
        close(animationType: animationType)
        isDismissing = false
    }
    func popLoomPage(_ page: LoomScreenController) {
        guard (pendingPage ?? pages.last) === page else { return }
        if page.asksBeforeLeaving(then: { [weak self, weak page] in if let page { self?.popLoomPage(page) } }) { return }
        pop(animated: true)
    }
    open func push(_ page: LoomScreenController, animated: Bool) {
        guard acceptsPages, page !== screen, pendingPage !== page, !pages.contains(where: { $0 === page }) else { return }
        cancelPendingPage()
        let container = screen.view.superview ?? screen.view
        pendingPage = page
        page.modal = modal
        page.isModalScreen = true
        page.pageHost = self
        page.modalTopInset = modal?.record?.answer["pageTop"]?.asCoordinate ?? 0
        page.modalBottomInset = screen.modalBottomInset
        page._frameRect = NSRect(origin: .zero, size: contentFrame.size)
        page.loadViewIfNeeded(page._frameRect)
        guard pendingPage === page else { return }
        page.view.frame = contentFrame.offsetBy(dx: contentFrame.width, dy: 0)
        page.view.autoresizingMask = []
        container.addSubview(page.view)
        page.onContentHeight = { [weak self, weak page] height in
            guard let self, let page, self.currentPage === page, height != self.lastContentHeight else { return }
            self.refresh()
        }
        let readiness = MetaDisposable()
        pageReadiness = readiness
        readiness.set((page.ready.get() |> filter { $0 } |> take(1) |> timeout(0.5, queue: .mainQueue(), alternate: .single(true)) |> deliverOnMainQueue).start(next: { [weak self, weak page] _ in
            guard let self, let page, self.pendingPage === page else { return }
            self.pendingPage = nil
            self.pageReadiness?.dispose()
            self.pageReadiness = nil
            let previous = self.currentPage
            self.pages.append(page)
            page.presentationOverride = page.presentationOverride ?? self.screen.presentationOverride
            self.transition(page, over: previous, pushing: true, animated: animated)
        }))
    }
    private func cancelPendingPage() {
        guard let page = pendingPage else { return }
        pendingPage = nil
        pageReadiness?.dispose()
        pageReadiness = nil
        page.view.removeFromSuperview()
        page.didRemovedFromStack()
    }
    open func pop(animated: Bool) {
        if pendingPage != nil { cancelPendingPage(); return }
        if let page = pages.popLast() { transition(page, over: currentPage, pushing: false, animated: animated) }
    }
    private func transition(_ page: LoomScreenController, over previous: LoomScreenController, pushing: Bool, animated: Bool) {
        let (incoming, outgoing) = pushing ? (page, previous) : (previous, page)
        outgoing.viewWillDisappear(animated)
        incoming.viewWillAppear(animated)
        let width = contentFrame.width, pageView = page.view, morphing = Self.morphs(page)
        pageView.frame = contentFrame
        let content = morphing ? previous.view : previous.platformView ?? previous.view
        let origin = modal?.rootView.containerFrame.origin ?? .zero
        func finish() {
            withExtendedLifetime(page) {
                pageView.removeFromSuperview()
                page.viewDidDisappear(animated)
                page.didRemovedFromStack()
            }
        }
        updateSize(animated, theme: true)
        incoming.view.frame = contentFrame
        let settled = modal?.rootView.containerFrame.origin ?? origin
        let motion = [Value.double(Double(width)), .bool(morphing), .double(Double(settled.x - origin.x)), .double(Double(settled.y - origin.y)), LoomDocumentModal.metrics["resize"] ?? .null, .double(Double(cornerRadius))]
        if morphing {
            if !animated {
                content.alphaValue = pushing ? 0 : 1
                if !pushing { finish() }
            } else if pushing {
                LoomHostMotion.host.play("pagePush", motion, [.play("page.incoming", on: pageView.layer), .play("page.outgoing", on: content.layer)])
                content.alphaValue = 0
            } else {
                content.alphaValue = 1
                LoomHostMotion.host.play("pagePop", motion, [.hold("page.outgoing", on: pageView.layer), .play("page.incoming", on: content.layer)], completion: finish)
                pageView.alphaValue = 0
            }
        } else {
            if !pushing { pageView.frame.origin.x += width }
            if animated {
                LoomHostMotion.host.play(pushing ? "pagePush" : "pagePop", motion, [.play("page.incoming", on: (pushing ? pageView : content).layer), .play("page.outgoing", on: (pushing ? content : pageView).layer)], completion: pushing ? nil : finish)
            } else if !pushing { finish() }
        }
        modal?.updateHeader(animated: animated)
        applyScrollHeaderState(headerIsActive(for: incoming), animated: !pushing)
        if pushing { previous.viewDidDisappear(animated) }
        incoming.viewDidAppear(animated)
        if let responder = incoming.firstResponder() { _ = window?.makeFirstResponder(responder) }
    }
    private var lastContentHeight: CGFloat = 0
    private var appliedScrollHeaderState: Bool?
    private func applyScrollHeaderState(_ state: Bool, animated: Bool) {
        appliedScrollHeaderState = state
        modal?.setHeaderActive(state, animated: animated)
    }
    public init(_ screen: LoomScreenController, size: NSSize = NSMakeSize(340, 300)) {
        (self.screen, meta) = (screen, screen.meta)
        screen.isModalScreen = true
        let width = screen.meta["size"]?.asString == "fixed" ? size.width : max(Self.minimumWidth, size.width)
        screen._frameRect = NSMakeRect(0, 0, width, size.height)
        self.modalFrame = screen._frameRect
        screen.hostModal = self
        screen.pageHost = self
    }
    #if DEBUG
    static func liveMetaNeedsReopen(from old: LoomRecord, to new: LoomRecord) -> Bool {
        ["presentation", "size", "fullScreen", "buttonFooter", "sizeToWindow"].contains { old[$0] != new[$0] }
    }
    func applyLiveMeta(from previous: LoomRecord) {
        let old = meta, contentShown = screen.isLoaded() && screen.view.window != nil
        let overrides = Dictionary(uniqueKeysWithValues: old.filter { previous[$0.key] != $0.value })
        let next = screen.meta.merging(overrides) { $1 }
        if old["width"] != next["width"] { screen._frameRect.size.width = CGFloat(next["width"]?.asDouble ?? LoomSkinHost.modalWidth(screen.screenId)) }
        if isFixedSize, old["height"] != next["height"], let height = next["height"]?.asDouble { screen._frameRect.size.height = CGFloat(height) }
        meta = next
        refresh(theme: true)
        applyScrollHeaderState(headerIsActive(for: currentPage), animated: false)
        if contentShown, screen.view.window == nil, !screen.reopenLive() {
            NSLog("Loom screen %@: the modal chrome dropped the content while applying the new header, reopen the modal", screen.screenId ?? "")
        }
    }
    func applyLivePageMeta(_ page: LoomScreenController) { if page === currentPage { refresh(theme: true) } }
    #endif
    open func viewDidLoad() {
        contentFrame = ContainerLayout.controller(modalFrame, bar: isFixedSize ? 0 : ContainerLayout.metric("bar"))
        screen.view.frame = contentFrame
        screen.view.autoresizingMask = []
        refresh()
        screen.readyIfLoaded()
        screen.onContentHeight = { [weak self] height in
            guard let self, self.currentPage === self.screen, height != self.lastContentHeight else { return }
            self.refresh()
        }
        guard presentation == nil else { return }
        appliedAppearance = appAppearance
        appearanceDisposable.set(appearanceSignal.start(next: { [weak self] appearance in
            guard let self, self.appliedAppearance != appearance else { return }
            self.appliedAppearance = appearance
            self.applyAppearance(appearance.presentation)
        }))
    }
    deinit {
        untrackAppearance()
        onDeinit?()
        appearanceDisposable.dispose()
        pageReadiness?.dispose()
    }
    public private(set) lazy var view = { modalLoad(); return screen.view }()
    public func isLoaded() -> Bool { loaded }
    weak var presentationWindow: HandlerWindow?
    public var window: HandlerWindow? { modal?.window ?? presentationWindow ?? screen.window }
    public var frame: NSRect { loaded ? contentFrame : modalFrame }
    public var modalSize: NSSize { frame.size }
    public func modalLoad() {
        guard !loaded else { return }
        loaded = true
        viewDidLoad()
    }
    public func modalAttach(_ modal: LoomDocumentModal?, window: LoomHostWindow) {
        self.modal = modal
        presentationWindow = nil
        modal?.updateChrome()
    }
    public func modalWhenReady(_ ready: @escaping () -> Void) -> () -> Void {
        let presentation = DispatchWorkItem(block: ready)
        let disposable = (screen.ready.get() |> take(1)).start(next: { [weak self] _ in
            guard let self, let modal = self.modal, self.meta["ready"] != nil else { return ready() }
            if self.dynamicSize { self.modalMeasure(modal.rootView.bounds.size) }
            DispatchQueue.main.async(execute: presentation)
        })
        return { disposable.dispose(); presentation.cancel() }
    }
    public func modalWillAppear() { viewWillAppear(true); dimWindowControls(true) }
    public func modalDidAppear(_ animated: Bool) { viewDidAppear(animated) }
    public func modalWillDisappear() { viewWillDisappear(true); dimWindowControls(false) }
    public func modalDidDisappear() { viewDidDisappear(true) }
    public func modalFirstResponder() -> LoomFocusTarget? { firstResponder() }
    public func modalLayout(_ frame: NSRect, duration: Double?, curve: String) {
        guard frame != contentFrame else { return }
        contentFrame = frame
        (Self.morphs(currentPage) ? [currentPage] : [screen] + pages).forEach { $0.view.frame = frame }
        pendingPage?.view.frame = frame.offsetBy(dx: frame.width, dy: 0)
    }
    open var contentBelowBackground: Bool { false }
    open var redirectMouseAfterClosing: Bool { false }
    public var handleAllEvents = true
    open var canBecomeResponder: Bool { handleAllEvents }
    private var afterDismissal: (() -> Void)?
    public func takeNavigationAfterDismissal() -> (() -> Void)? {
        defer { afterDismissal = nil }
        return afterDismissal
    }
    func dismissForNavigation(then proceed: @escaping () -> Void) {
        afterDismissal = proceed
        modalBackgroundClick()
        takeNavigationAfterDismissal()?()
    }
    open func modalBackgroundClick() {
        if !currentPage.handle("backdropClick") { _ = modal?.route("defaultBackground") }
    }
    private var tracksAppearance = false
    private func trackAppearance() {
        guard let screen = analyticsScreen else { return }
        tracksAppearance = true
        Analytics.shared.screens.show(ObjectIdentifier(self), screen: screen, context: analyticsContext)
    }
    private func untrackAppearance() {
        guard tracksAppearance else { return }
        tracksAppearance = false
        Analytics.shared.screens.didDeinit(ObjectIdentifier(self))
    }
    private var chromeFlags: LoomRecord { modal?.record?.answer ?? [:] }
    public var chromePage: LoomScreenController? { chromeScreen }
    public var chromeFacts: LoomRecord {
        let window = measured ?? modal?.window.contentHost?.frame.size ?? .zero, frame = screen._frameRect.size
        return ["root": .record(screen.chromeFacts(meta)), "page": pages.last.map { .record($0.chromeFacts($0.meta)) } ?? .null,
                "shared": .bool(usesActivePageChrome), "close": .bool(installsCloseButton),
                "size": [.double(Double(frame.width)), .double(Double(frame.height))], "window": [.double(Double(window.width)), .double(Double(window.height))],
                "footerView": footerView.map { [.double(Double($0.frame.width)), .double(Double($0.frame.height))] } ?? .null]
    }
    public func chromeDidChange(_ answer: LoomRecord) {
        let top = answer["top"]?.asCoordinate ?? 0, pageTop = answer["pageTop"]?.asCoordinate ?? 0, bottom = answer["bottom"]?.asCoordinate ?? 0
        for page in [screen] + pages + [pendingPage].compactMap({ $0 }) {
            let top = page === screen ? top : pageTop
            if page.modalTopInset != top { page.modalTopInset = top }
            if page.modalBottomInset != bottom { page.modalBottomInset = bottom }
        }
    }
    public func headerAction(_ name: String) {
        switch name {
        case "close": if closable, !screen.handle("closeButton") { close() }
        case "pop": if let page = pages.last { popLoomPage(page) }
        case "done": currentPage.pressDone()
        case "rightButton": chromeScreen.handle(name)
        default: currentPage.handle(name)
        }
    }
    func screenChromeDidUpdate(_ page: LoomScreenController) { if page === screen || page === currentPage { refresh() } }
    func screenDidScroll(_ page: LoomScreenController) {
        guard let modal, currentPage === page else { return }
        let next = headerIsActive(for: page)
        guard next != appliedScrollHeaderState else { return }
        appliedScrollHeaderState = next
        modal.setHeaderActive(next, animated: true)
    }
    private func headerIsActive(for page: LoomScreenController?) -> Bool {
        if pages.isEmpty, case .bool(false)? = meta["headerEdge"] { return false }
        let offset = page?.platformView?.pageScroll.map { $0.scrollOffset.y - (chromeFlags["masked"] == true ? $0.contentInsetTop : 0) } ?? 0
        return offset > 0 || (pages.isEmpty && meta["headerActive"]?.isTruthy == true)
    }
    open var closable: Bool {
        if let page = pages.last, Self.morphs(page), case let .string(slot)? = page.meta["closable"], page.slotValue(slot)?.isTruthy == false { return false }
        switch meta["closable"] {
        case let .bool(closable)?: return closable
        case let .string(slot)?: return screen.slotValue(slot)?.isTruthy ?? true
        default: return true
        }
    }
    open var isFullScreen: Bool { meta["fullScreen"]?.isTruthy == true }
    open var cornerRadius: CGFloat { isFullScreen ? 0 : LoomSkinHost.cornerRadius(ContainerLayout.metric("modalCorner"), screen: meta["sensitive"]?.isTruthy == true ? nil : screen.screenId) }
    open var chromeScreenId: String? { isFullScreen || meta["sensitive"]?.isTruthy == true ? nil : screen.screenId }
    open var isVisualEffectBackground: Bool { meta["backdrop"]?.asString == "blur" }
    open var background: PlatformColor { meta["dim"]?.isTruthy == false || isVisualEffectBackground ? .clear : LoomSkinHost.dim(screen: chromeScreenId) ?? PlatformColor(UInt32(ContainerLayout.metric("dimRGB")), ContainerLayout.metric("dim")) }
    open var dynamicSize: Bool { !isFixedSize || windowSizeSlot != nil }
    private var isFixedSize: Bool { meta["size"]?.asString == "fixed" }
    private var windowSizeSlot: String? { isFixedSize ? meta["sizeToWindow"]?.asString : nil }
    private func documentSize(forWindow window: NSSize, slot: String) -> NSSize? {
        guard window.width > 0, window.height > 0, screen.isLoaded() else { return nil }
        screen.handle("windowSize", [.double(Double(window.width)), .double(Double(window.height))])
        guard case let .list(values)? = screen.slotValue(slot), values.count == 2,
              let width = values[0].asDouble, let height = values[1].asDouble, width > 0, height > 0 else { return nil }
        return NSMakeSize(CGFloat(width), CGFloat(height))
    }
    open var responderPriority: HandlerPriority { meta["priority"]?.asString == "supreme" || modal?.isOverlay == true ? .supreme : .modal }
    open var shouldCloseAllTheSameModals: Bool { false }
    private var measured: NSSize?
    open func modalMeasure(_ size: NSSize) {
        if let slot = windowSizeSlot {
            if let fitted = documentSize(forWindow: modal?.window.contentHost?.frame.size ?? size, slot: slot), fitted != screen._frameRect.size {
                screen._frameRect.size = fitted
                modal?.resize(to: fitted, animated: false)
            }
            return
        }
        guard !isFixedSize else { return }
        measured = size
        lastContentHeight = currentPage.listHeight
        modal?.updateChrome(resizes: true, forced: true)
        measured = nil
    }
    open func updateSize(_ animated: Bool) { updateSize(animated, theme: false) }
    private func updateSize(_ animated: Bool, theme: Bool) { modal?.updateChrome(theme: theme, resizes: true, forced: true, animated: animated) }
    static func morphs(_ page: LoomScreenController) -> Bool { page.meta["pageTransition"]?.asString == "morph" }
    private func applyAppearance(_ theme: TelegramPresentationTheme) {
        screen.applyAppearance(theme)
        pages.forEach { $0.applyAppearance(theme) }
        modal?.updateChrome(theme: true)
        onAppear?(self)
    }
}
