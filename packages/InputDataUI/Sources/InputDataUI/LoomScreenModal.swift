import Foundation
import LoomCore
import LoomUI
import PlatformServices; import Colors; import FoundationUtils
import SwiftSignalKit
import TelegramTheme
import AppAnalytics
open class LoomScreenModal: ModalPresentable {
    public var modal: LoomDocumentModal?
    public var analyticsContext: AnalyticsContext?
    public var onDeinit: (() -> Void)?
    public var analyticsScreen: AnalyticsScreen?
    public var agentScreen: LoomScreenReport { currentPage.agentScreen }
    public var modalFrame: NSRect
    private var contentFrame: NSRect = .zero
    private var loaded = false
    public static let contentTopInset: CGFloat = 46
    static let minimumWidth: CGFloat = 280
    public let screen: LoomScreenController
    private let interactions: ModalInteractions?
    private let keepsHeaderEdge: Bool
    private let chromeTheme: ModalTheme?
    private var keepsHeaderEdgeVisible: Bool { keepsHeaderEdge || meta["keepsHeaderEdgeVisible"]?.isTruthy == true }
    var hidesInactiveHeaderTitle = false
    public var leftModalHeader: ModalHeaderData? { didSet { updateHeaderInset() } }
    public var meta: LoomRecord {
        didSet {
            appliedHeader = nil
            updateHeaderInset()
        }
    }
    public var onAppear: ((LoomScreenModal) -> Void)?
    private var pages: [LoomScreenController] = []
    private var pendingPage: LoomScreenController?
    private var pageReadiness: MetaDisposable?
    public var currentPage: LoomScreenController { pages.last ?? screen }
    open var usesActivePageChrome: Bool { meta["activePageChrome"]?.isTruthy == true }
    open var headerContentInset: CGFloat { stateChrome.headerInset ?? Self.inset(meta["headerContentInset"]) ?? Self.contentTopInset }
    private static func inset(_ value: Value?) -> CGFloat? {
        value?.asDouble.flatMap { $0.isFinite && $0 >= 0 ? CGFloat($0) : nil }
    }
    private var chromeScreen: LoomScreenController { usesActivePageChrome ? currentPage : screen }
    private var chromeMeta: LoomRecord { chromeScreen === screen ? meta : chromeScreen.meta }
    private var acceptsPages = true
    private var isDismissing = false
    private let appearanceDisposable = MetaDisposable()
    private weak var appliedTheme: PresentationTheme?
    private weak var appliedLanguage: AnyObject?
    private var appliedAppearance: Appearance?
    private var installsDefaultCloseButton = false
    public var presentation: TelegramPresentationTheme?
    private var activeTheme: TelegramPresentationTheme { presentation ?? theme }
    public func installCloseButton(presentation: TelegramPresentationTheme? = nil) {
        installsDefaultCloseButton = true
        leftModalHeader = ModalHeaderData(image: (presentation ?? activeTheme).icons[.modalClose], handler: { [weak self] in
            if let self, closable, !screen.handle("closeButton") { close() }
        })
    }
    open func viewWillAppear(_ animated: Bool) {
        if let container = screen.view.superview {
            for page in pages + [pendingPage].compactMap({ $0 }) where page.view.superview !== container { container.addSubview(page.view) }
        }
        acceptsPages = true
        if meta["single"]?.isTruthy == true, let id = screen.screenId, let window = modal?.window {
            for case let other as LoomScreenModal in LoomModals.controllers(in: window) where other !== self && other.screen.screenId == id { other.modal?.close() }
        }
        if pages.isEmpty, meta["headerActive"]?.isTruthy == true { applyScrollHeaderState(headerIsActive(for: nil), animated: false) }
        currentPage.viewWillAppear(animated)
        prepareButton()
    }
    private func prepareButton() {
        guard !buttonReady else { return }
        buttonReady = true
        if meta["buttonShadow"]?.isTruthy == true { interactions?.updateFooter { $0.shadow = true } }
        applyButtonState()
    }
    open func viewDidAppear(_ animated: Bool) {
        if canBecomeResponder, let window {
            if becomeFirstResponder() == true { window.refocus() }
            else { _ = window.makeFirstResponder(window.focusTarget) }
        }
        trackAppearance()
        currentPage.viewDidAppear(animated)
        if hasHeader || interactions != nil {
            let state = headerIsActive(for: currentPage.loomView?.firstScroll())
            if !keepsHeaderEdgeVisible || isFixedSize || interactions != nil || state { applyScrollHeaderState(state, animated: false) }
        }
        prepareButton()
        applyHeaderState()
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
        if pendingPage == nil { currentPage.handle("primary", directInput: directInput) }
    }
    open func escapeKeyAction() -> KeyHandlerResult {
        guard pendingPage != nil || !pages.isEmpty else { return screen.runKey("escape") ? .invoked : .rejected }
        if pendingPage == nil, let page = pages.last, Self.morphs(page), page.handle("close") { return .invoked }
        pop(animated: true)
        return .invoked
    }
    open func close(animationType: ModalAnimationCloseBehaviour = .common) {
        let page = chromeScreen
        if !isDismissing, !page.isFinishing, page.handle("close") { return }
        page.loomView?.runtime.cancelScheduledActions()
        modal?.close(animationType: animationType)
    }
    public func closeDirectly(animationType: ModalAnimationCloseBehaviour = .common) {
        isDismissing = true
        close(animationType: animationType)
        isDismissing = false
    }
    func popLoomPage(_ page: LoomScreenController) {
        if (pendingPage ?? pages.last) === page { pop(animated: true) }
    }
    open func push(_ page: LoomScreenController, animated: Bool) {
        guard acceptsPages, page !== screen, pendingPage !== page, !pages.contains(where: { $0 === page }) else { return }
        cancelPendingPage()
        let container = screen.view.superview ?? screen.view
        pendingPage = page
        page.modal = modal
        page.isModalScreen = true
        page.pageHost = self
        page.modalTopInset = headerContentInset
        page.modalBottomInset = screen.modalBottomInset
        page._frameRect = NSRect(origin: .zero, size: contentFrame.size)
        page.loadViewIfNeeded(page._frameRect)
        guard pendingPage === page else { return }
        page.view.frame = contentFrame.offsetBy(dx: contentFrame.width, dy: 0)
        page.view.autoresizingMask = []
        container.addSubview(page.view)
        page.onContentHeight = { [weak self, weak page] height in
            guard let self, let page, self.currentPage === page, height != self.lastContentHeight else { return }
            self.lastContentHeight = height
            self.updateSize(true)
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
            self.transition(page, over: previous, pushing: true, animated: animated)
        }))
    }
    private func cancelPendingPage() {
        settleResizeWork?.cancel()
        settleResizeWork = nil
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
        let incoming = pushing ? page : previous
        let outgoing = pushing ? previous : page
        outgoing.viewWillDisappear(animated)
        incoming.viewWillAppear(animated)
        let width = contentFrame.width
        let pageView = page.view
        pageView.frame = contentFrame
        let content = previous.loomView ?? previous.view
        func finish(_: Bool) {
            withExtendedLifetime(page) {
                pageView.removeFromSuperview()
                page.viewDidDisappear(animated)
                page.didRemovedFromStack()
            }
        }
        let morphing = Self.morphs(page)
        let motion = [Value.double(Double(width)), .bool(morphing)]
        if morphing {
            if !animated {
                Hosts.current.fade(content, to: pushing ? 0 : 1, animated: false)
                if !pushing { finish(true) }
            } else if pushing {
                LoomHostMotion.host.play("pagePush", motion, [.play("page.incoming", on: pageView.layer), .play("page.outgoing", on: content.layer)])
                Hosts.current.fade(content, to: 0, animated: false)
            } else {
                Hosts.current.fade(content, to: 1, animated: false)
                LoomHostMotion.host.play("pagePop", motion, [.hold("page.outgoing", on: pageView.layer), .play("page.incoming", on: content.layer)]) { finish(true) }
                Hosts.current.fade(pageView, to: 0, animated: false)
            }
        } else {
            if !pushing {
                (animated ? ContainedViewLayoutTransition.animated(duration: 0.35, curve: .spring) : .immediate)
                    .updateFrame(view: pageView, frame: contentFrame.offsetBy(dx: width, dy: 0), completion: finish)
            }
            if animated {
                LoomHostMotion.host.play(pushing ? "pagePush" : "pagePop", motion, pushing ? [.play("page.incoming", on: pageView.layer), .play("page.outgoing", on: content.layer)] : [.play("page.incoming", on: content.layer)])
            }
        }
        if pushing ? (morphing || Self.morphs(previous)) : morphing { applyButtonState(force: true) }
        lastContentHeight = incoming.listHeight
        updateSize(animated)
        modal?.updateLocalizationAndTheme(theme: activeTheme)
        if usesActivePageChrome {
            appliedHeader = nil
            appliedRight = nil
            applyButtonState(force: true)
            applyStateChrome()
        }
        modal?.updateHeader(animated: animated)
        applyScrollHeaderState(headerIsActive(for: incoming.loomView?.firstScroll()), animated: !pushing)
        if pushing { previous.viewDidDisappear(animated) }
        incoming.viewDidAppear(animated)
        if let responder = incoming.firstResponder() { _ = window?.makeFirstResponder(responder) }
        scheduleSettleResize()
    }
    private var lastContentHeight: CGFloat = 0
    private var appliedScrollHeaderState: Bool?
    private var settleResizeWork: DispatchWorkItem?
    private func scheduleSettleResize() {
        settleResizeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.settleResizeWork = nil
            self?.updateSize(false)
        }
        settleResizeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36, execute: work)
    }
    private func applyScrollHeaderState(_ state: Bool, animated: Bool) {
        appliedScrollHeaderState = state
        modal?.setHeaderActive(state, animated: animated)
    }
    public init(_ screen: LoomScreenController, modalInteractions: ModalInteractions? = nil, size: NSSize = NSMakeSize(340, 300), keepsHeaderEdgeVisible: Bool = false, chromeTheme: ModalTheme? = nil) {
        keepsHeaderEdge = keepsHeaderEdgeVisible
        self.chromeTheme = chromeTheme
        self.screen = screen
        self.interactions = modalInteractions
        self.meta = screen.meta
        screen.isModalScreen = true
        screen.modalBottomInset = modalInteractions.map { $0.contentFlowsBehind ? $0.height : 0 } ?? 0
        let width = screen.meta["size"]?.asString == "fixed" ? size.width : max(Self.minimumWidth, size.width)
        screen._frameRect = NSMakeRect(0, 0, width, size.height)
        self.modalFrame = screen._frameRect
        screen.hostModal = self
        screen.pageHost = self
        updateHeaderInset()
    }
    #if DEBUG
    static let liveReopenMetaKeys = ["presentation", "size", "fullScreen", "cancelButton", "cancelButtonState", "modalWidthState", "buttonFooter", "buttonLayout", "cancelStyle", "cancelAlign", "buttonBorder", "buttonHeight", "buttonHeightState", "buttonInset", "contentFlowsBehind", "buttonShadow", "footerFade", "backdrop", "dim", "activePageChrome", "sizeToWindow"]
    static func liveMetaNeedsReopen(from old: LoomRecord, to new: LoomRecord) -> Bool {
        (old["button"] == nil) != (new["button"] == nil) || liveReopenMetaKeys.contains { old[$0] != new[$0] }
    }
    func applyLiveMeta(from previous: LoomRecord) {
        let old = meta
        let contentShown = screen.isLoaded() && screen.view.window != nil
        let overrides = Dictionary(uniqueKeysWithValues: old.filter { previous[$0.key] != $0.value })
        meta = screen.meta.merging(overrides) { $1 }
        applyStateChrome()
        let changed: (String) -> Bool = { old[$0] != self.meta[$0] }
        if changed("closeButton") { syncCloseButton() }
        if changed("headerContentInset") { pages.forEach { $0.modalTopInset = headerContentInset } }
        if changed("button"), let key = meta["button"]?.asString, let oldKey = old["button"]?.asString,
           let interactions, interactions.acceptTitle == screen.localize(oldKey) {
            interactions.acceptTitle = screen.localize(key)
        }
        applyButtonState(force: true)
        if changed("modalBackground") || changed("modalListBackground") || changed("border") { modal?.updateAppearance() }
        if changed("width") {
            let width = CGFloat(meta["width"]?.asDouble ?? 340)
            screen._frameRect.size.width = isFixedSize ? width : max(Self.minimumWidth, width)
        }
        if isFixedSize, changed("height"), let height = meta["height"]?.asDouble { screen._frameRect.size.height = CGFloat(height) }
        appliedHeader = nil
        appliedRight = nil
        modal?.updateHeader(animated: false)
        if isFixedSize { modal?.resize(to: screen._frameRect.size, animated: true) } else { updateSize(true) }
        if hasHeader || interactions != nil { applyScrollHeaderState(headerIsActive(for: currentPage.loomView?.firstScroll()), animated: false) }
        if contentShown, screen.view.window == nil, !screen.reopenLive() {
            NSLog("Loom screen %@: the modal chrome dropped the content while applying the new header, reopen the modal", screen.screenId ?? "")
        }
    }
    func applyLivePageMeta(_ page: LoomScreenController) {
        guard page === currentPage else { return }
        applyStateChrome()
        appliedHeader = nil
        appliedRight = nil
        modal?.updateHeader(animated: false)
        applyButtonState(force: true)
    }
    #endif
    open func viewDidLoad() {
        contentFrame = ContainerLayout.controller(modalFrame, bar: isFixedSize ? 0 : ContainerLayout.metric("bar"))
        screen.view.frame = contentFrame
        screen.view.autoresizingMask = []
        applyStateChrome()
        screen.readyIfLoaded()
        lastContentHeight = screen.listHeight
        screen.onContentHeight = { [weak self] height in
            guard let self, self.currentPage === self.screen, height != self.lastContentHeight else { return }
            self.lastContentHeight = height
            self.updateSize(true)
        }
        modal?.updateLocalizationAndTheme(theme: activeTheme)
        guard presentation == nil else { return }
        appliedAppearance = appAppearance
        appearanceDisposable.set(appearanceSignal.start(next: { [weak self] appearance in
            guard let self, self.appliedAppearance != appearance else { return }
            self.appliedAppearance = appearance
            self.updateLocalizationAndTheme(theme: appearance.presentation)
        }))
    }
    deinit {
        untrackAppearance()
        onDeinit?()
        settleResizeWork?.cancel()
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
    }
    public func modalWhenReady(_ ready: @escaping () -> Void) -> () -> Void {
        let presentation = DispatchWorkItem(block: ready)
        let disposable = (screen.ready.get() |> take(1)).start(next: { [weak self] _ in
            guard let self, let modal = self.modal, self.meta["ready"] != nil else { return ready() }
            if self.dynamicSize { self.modalMeasure(modal.rootView.bounds.size) }
            DispatchQueue.main.async(execute: presentation)
        })
        return {
            disposable.dispose()
            presentation.cancel()
        }
    }
    public func modalWillAppear() { viewWillAppear(true); dimWindowControls(true) }
    public func modalDidAppear(_ animated: Bool) { viewDidAppear(animated) }
    public func modalWillDisappear() { viewWillDisappear(true); dimWindowControls(false) }
    public func modalDidDisappear() { viewDidDisappear(true) }
    public func modalFirstResponder() -> LoomFocusTarget? { firstResponder() }
    public func modalLayout(_ frame: NSRect, duration: Double?, curve: String) {
        guard frame != contentFrame else { return }
        let resized = frame.size != contentFrame.size
        contentFrame = frame
        screen.view.frame = frame
        guard resized else { return }
        pages.forEach { $0.view.frame = frame }
        pendingPage?.view.frame = frame.offsetBy(dx: frame.width, dy: 0)
    }
    open var contentBelowBackground: Bool { false }
    open var redirectMouseAfterClosing: Bool { false }
    public var handleAllEvents = true
    open var canBecomeResponder: Bool { handleAllEvents }
    open func modalBackgroundClick() {
        if !currentPage.handle("backdropClick") { _ = modal?.route("defaultBackground") }
    }
    private var tracksAppearance = false
    private func trackAppearance() {
        guard let screen = analyticsScreen ?? AnalyticsCoverage.screenForClass[String(describing: type(of: self))] else { return }
        tracksAppearance = true
        Analytics.shared.screens.show(ObjectIdentifier(self), screen: screen, context: analyticsContext)
    }
    private func untrackAppearance() {
        guard tracksAppearance else { return }
        tracksAppearance = false
        Analytics.shared.screens.didDeinit(ObjectIdentifier(self))
    }
    private struct ButtonInput: Equatable {
        var record: Value?
        var enabled: Bool?
        var fallbackTitle: String?
        var destructive: Bool
        var morphedHidden: Bool
    }
    private lazy var expandedBarHeight: CGFloat = interactions.flatMap { $0.height > 0 ? $0.height : nil } ?? 60
    private var appliedButton: ButtonInput?
    private var buttonReady = false
    func screenChromeDidUpdate(_ page: LoomScreenController) {
        if page === screen || page === chromeScreen { applyStateChrome() }
        if page !== chromeScreen, page === currentPage,
           page.meta["rightButton"] != nil && rightButtonSpec(for: page) != appliedRight?.spec || subtitle(of: page, meta: page.meta) != appliedPageSubtitle {
            modal?.updateHeader(animated: false)
        }
        guard page === chromeScreen else { return }
        applyButtonState()
        applyHeaderState()
    }
    private func applyButtonState(force: Bool = false) {
        guard buttonReady, let interactions else { return }
        let meta = chromeMeta
        let page = chromeScreen
        let runtime = page.loomView?.runtime
        let input = ButtonInput(
            record: meta["buttonState"]?.asString.flatMap { runtime?.value(of: $0) },
            enabled: meta["buttonEnabled"]?.asString.flatMap { runtime?.value(of: $0)?.isTruthy },
            fallbackTitle: usesActivePageChrome ? meta["button"]?.asString : nil,
            destructive: meta["buttonStyle"]?.asString == "destructive",
            morphedHidden: currentPage !== screen && Self.morphs(currentPage) && currentPage.meta["button"] == nil
        )
        guard force || input != appliedButton else { return }
        appliedButton = input
        let r: LoomRecord = if case let .record(dict)? = input.record { dict } else { [:] }
        let collapsed = input.morphedHidden ? true : r["collapsed"]?.isTruthy
        if let collapsed, collapsed != (interactions.height == 0) {
            modal?.setInteractionHeight(height: collapsed ? 0 : expandedBarHeight)
            updateSize(true)
        }
        let imageName = r["image"]?.asString ?? ""
        let theme = page.environment.context.theme
        let image = imageName.isEmpty ? nil : theme.images?(imageName)
        let extraImage = r["extraImage"]?.asString ?? ""
        let badge = r["badge"]?.asString ?? ""
        let enabled = input.enabled ?? r["enabled"]?.isTruthy ?? true
        interactions.updateFooter { done in
            if let title = r["title"]?.asString ?? input.fallbackTitle { done.title = page.localize(title) }
            done.subtitle = r["subtitle"]?.asString.flatMap { $0.isEmpty ? nil : $0 }
            done.hidden = input.morphedHidden || r["hidden"]?.isTruthy == true
            done.enabled = enabled
            done.loading = r["loading"]?.isTruthy == true
            done.destructive = r["destructive"]?.isTruthy ?? input.destructive
            done.image = image
            done.extraImage = extraImage
            if !extraImage.isEmpty { done.extraEnabled = r["extraEnabled"]?.isTruthy ?? enabled }
            done.badge = badge
            done.imageInset = image == nil && badge.isEmpty ? 6 : CGFloat(r["imageInset"]?.asDouble ?? 0)
            done.accent = r["accent"]?.asString.flatMap { Self.themeColor(.string($0), in: theme) }.map { PlatformColor($0) }
            done.accentText = r["text"]?.asString.flatMap { Self.themeColor(.string($0), in: theme) }.map { PlatformColor($0) }
        }
    }
    private struct HeaderState: Equatable {
        var title: Value?
        var subtitle: String?
        var right: Value?
        var badge: Value?
    }
    private var appliedHeader: HeaderState?
    private var appliedRight: (spec: Value, data: ModalHeaderData?)?
    private var appliedPageSubtitle: String?
    private var currentTitle: String {
        let page = chromeScreen
        guard let slot = chromeMeta["titleState"]?.asString else { return page.defaultBarTitle }
        let value = page.loomView?.runtime.value(of: slot)
        if case let .record(fields)? = value, let text = fields["text"]?.asString, !text.isEmpty { return text }
        if let key = value?.asString, !key.isEmpty { return page.localize(key) }
        return page.defaultBarTitle
    }
    private var currentSubtitle: String? { subtitle(of: chromeScreen, meta: chromeMeta) }
    private func subtitle(of page: LoomScreenController, meta: LoomRecord) -> String? {
        if let slot = meta["subtitleState"]?.asString {
            return page.loomView?.runtime.value(of: slot)?.asString.flatMap { $0.isEmpty ? nil : $0 }
        }
        return meta["subtitle"]?.asString.map { page.localize($0) }
    }
    private var currentBadge: ModalHeaderBadge? {
        let page = chromeScreen
        guard let slot = chromeMeta["titleBadgeState"]?.asString, case let .record(fields)? = page.loomView?.runtime.value(of: slot),
              let text = fields["text"]?.asString, !text.isEmpty else { return nil }
        return ModalHeaderBadge(text: page.localize(text),
                                background: Self.badgeColor(fields["background"]) ?? PlatformColor(red: 0.77, green: 0.64, blue: 1, alpha: 1),
                                foreground: Self.badgeColor(fields["color"]) ?? PlatformColor(red: 0.12, green: 0.08, blue: 0.2, alpha: 1))
    }
    private static func badgeColor(_ value: Value?) -> PlatformColor? {
        guard var hex = value?.asString else { return nil }
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, let rgb = UInt32(hex, radix: 16) else { return nil }
        return PlatformColor(red: CGFloat((rgb >> 16) & 0xff) / 255, green: CGFloat((rgb >> 8) & 0xff) / 255, blue: CGFloat(rgb & 0xff) / 255, alpha: 1)
    }
    private func rightButtonSpec(for page: LoomScreenController) -> Value? {
        guard let slot = (page === screen ? meta : page.meta)["rightButton"]?.asString else { return nil }
        return page.loomView?.runtime.value(of: slot) ?? page.document.state.first { $0.name == slot }?.initial
    }
    private func rightHeader(for page: LoomScreenController) -> ModalHeaderData? {
        guard let spec = rightButtonSpec(for: page) else { return nil }
        if let applied = appliedRight, applied.spec == spec { return applied.data }
        guard case let .record(r) = spec, r["hidden"]?.isTruthy != true else { appliedRight = (spec, nil); return nil }
        let click: () -> Void = { [weak self] in self?.chromeScreen.handleAnchoredAtClickedControl("rightButton") }
        let label = r["label"].map { page.localize($0.text) }
        let data: ModalHeaderData?
        if let title = r["title"]?.asString, !title.isEmpty {
            data = ModalHeaderData(title: title, handler: click, isCloseButton: false, accessibilityLabel: label ?? title)
        } else if (r["image"]?.asString ?? "").isEmpty, let letter = r["letter"]?.asString {
            let size = r["size"]?.asDouble ?? 36
            let glyph: Value = .record(["letter": .string(letter), "color": .string(r["color"]?.asString ?? "accent"),
                                        "width": .double(size), "radius": .double(r["cornerRadius"]?.asDouble ?? size / 2)])
            data = ModalHeaderData(handler: click, isCloseButton: false, accessibilityLabel: label, letter: glyph)
        } else if let image = rightHeaderImage(r, page: page) {
            data = ModalHeaderData(image: image, handler: click, isCloseButton: r["plain"]?.isTruthy != true, accessibilityLabel: label)
        } else {
            data = nil
        }
        appliedRight = (spec, data)
        return data
    }
    private var rightImage: (name: String, side: CGFloat, radius: CGFloat, request: LoomImageRequest?, image: LoomPixelImage?)?
    private func rightHeaderImage(_ r: LoomRecord, page: LoomScreenController) -> LoomPixelImage? {
        guard let name = r["image"]?.asString, !name.isEmpty else { return nil }
        if let image = page.environment.context.theme.images?(name) { return image }
        guard let source = page.images, source.handles(name) else { return nil }
        let side = CGFloat(r["size"]?.asDouble ?? 24)
        let radius = CGFloat(r["cornerRadius"]?.asDouble ?? 0)
        if let current = rightImage, current.name == name, current.side == side, current.radius == radius { return current.image }
        rightImage?.request?.cancel()
        rightImage = (name, side, radius, nil, nil)
        var synchronous = true
        let scale = window?.backingScaleFactor ?? Platform.current.screens.main?.backingScaleFactor ?? 2
        let options = LoomImageOptions(contentMode: "fill", topLeft: radius, topRight: radius, bottomLeft: radius, bottomRight: radius)
        let request = source.loadImage(name, size: CGSize(width: side, height: side), scale: scale, options: options) { [weak self] image, _ in
            guard let self, let image, self.rightImage?.name == name else { return }
            self.rightImage?.image = image
            guard !synchronous else { return }
            self.appliedRight = nil
            self.modal?.updateHeader(animated: false)
        }
        synchronous = false
        rightImage?.request = request
        return rightImage?.image
    }
    private func applyHeaderState() {
        let page = chromeScreen
        let meta = chromeMeta
        guard meta["titleState"] != nil || meta["subtitleState"] != nil || meta["rightButton"] != nil || meta["titleBadgeState"] != nil else { return }
        let state = HeaderState(
            title: meta["titleState"]?.asString.flatMap { page.loomView?.runtime.value(of: $0) },
            subtitle: meta["subtitleState"]?.asString.flatMap { page.loomView?.runtime.value(of: $0)?.asString },
            right: rightButtonSpec(for: page),
            badge: meta["titleBadgeState"]?.asString.flatMap { page.loomView?.runtime.value(of: $0) }
        )
        guard state != appliedHeader else { return }
        appliedHeader = state
        modal?.updateHeader(animated: false)
    }
    open var modalHeader: (left: ModalHeaderData?, center: ModalHeaderData?, right: ModalHeaderData?)? {
        if let page = pages.last {
            appliedPageSubtitle = subtitle(of: page, meta: page.meta)
            let center = usesActivePageChrome ? ModalHeaderData(title: currentTitle, subtitle: currentSubtitle, badge: currentBadge) : ModalHeaderData(title: page.defaultBarTitle, subtitle: appliedPageSubtitle)
            return (page.leftModalHeader, center, page.doneModalHeader ?? (usesActivePageChrome || page.meta["rightButton"] != nil ? rightHeader(for: page) : nil))
        }
        guard hasHeader else { return nil }
        return (leftModalHeader, ModalHeaderData(title: currentTitle, subtitle: currentSubtitle, badge: currentBadge), rightHeader(for: screen))
    }
    func screenDidScroll(_ page: LoomScreenController, scroll: Element) {
        guard let modal, currentPage === page, page.loomView?.firstScroll() === scroll else { return }
        let next = headerIsActive(for: scroll)
        guard next != appliedScrollHeaderState else { return }
        appliedScrollHeaderState = next
        if modalHeader != nil || interactions != nil { modal.setHeaderActive(next, animated: true) }
    }
    private func headerIsActive(for scroll: Element?) -> Bool {
        if pages.isEmpty, case .bool(false)? = meta["headerEdge"] { return false }
        let usesContentMask = !contentBelowBackground && interactions?.shadowAsContentMask != false && interactions?.contentFlowsBehind != false
        let offset = scroll.map { $0.scrollOffset.y - (usesContentMask ? $0.contentInsetTop : 0) } ?? 0
        return offset > 0 || (pages.isEmpty && meta["headerActive"]?.isTruthy == true)
    }
    private struct StateChrome: Equatable {
        var background: Value?
        var listBackground: Value?
        var closeButton: Bool?
        var border: Bool?
        var header: Bool?
        var headerInset: CGFloat?
        var buttonHeight: CGFloat?
    }
    private var appliedStateChrome = StateChrome()
    private var stateChrome: StateChrome {
        func value(_ key: String, _ meta: LoomRecord, _ page: LoomScreenController) -> Value? { meta[key]?.asString.flatMap(page.slotValue) }
        func fill(_ key: String) -> Value? { value(key, chromeMeta, chromeScreen).flatMap { $0 == .null || $0 == .string("") ? nil : $0 } }
        func flag(_ key: String) -> Bool? { if case let .bool(flag)? = value(key, meta, screen) { return flag }; return nil }
        return StateChrome(
            background: fill("modalBackgroundState"),
            listBackground: fill("modalListBackgroundState"),
            closeButton: flag("closeButtonState"),
            border: flag("borderState"),
            header: flag("headerState"),
            headerInset: Self.inset(value("headerContentInsetState", meta, screen)),
            buttonHeight: meta["buttonFooter"] == nil ? Self.inset(value("buttonHeightState", meta, screen)).flatMap { $0 > 0 ? $0 : nil } : nil
        )
    }
    private func applyStateChrome() {
        let presented = screen.isLoaded() && screen.view.window != nil
        let widthChanged = updateStateWidth()
        let previous = appliedStateChrome
        let next = stateChrome
        guard widthChanged || next != previous else { return }
        appliedStateChrome = next
        screen.holdsReady = true
        defer { screen.holdsReady = false }
        if next.closeButton != previous.closeButton { syncCloseButton() }
        if next != previous { modal?.updateAppearance() }
        let headerChanged = next.header != previous.header || next.closeButton != previous.closeButton
        let insetChanged = next.headerInset != previous.headerInset
        let barChanged = next.buttonHeight != previous.buttonHeight && applyBarHeight(next.buttonHeight)
        let resizes = widthChanged || headerChanged || insetChanged || barChanged
        if resizes, isFixedSize {
            modal?.resize(to: screen._frameRect.size, animated: presented)
            if !presented, loaded { modalLayout(screen._frameRect, duration: nil, curve: "") }
        }
        if headerChanged || insetChanged { updateHeaderInset() }
        if insetChanged {
            pages.forEach { $0.modalTopInset = headerContentInset }
            pendingPage?.modalTopInset = headerContentInset
        }
        if resizes, !isFixedSize, presented || next == StateChrome() { updateSize(presented) }
        if headerChanged, presented, modalHeader != nil || interactions != nil {
            applyScrollHeaderState(headerIsActive(for: currentPage.loomView?.firstScroll()), animated: false)
        }
    }
    var showsCloseButton: Bool { stateChrome.closeButton ?? (meta["closeButton"]?.isTruthy == true) }
    func syncCloseButton() {
        if showsCloseButton {
            if leftModalHeader == nil { installCloseButton(presentation: presentation) }
        } else if installsDefaultCloseButton {
            installsDefaultCloseButton = false
            if leftModalHeader?.isCloseButton == true { leftModalHeader = nil }
        }
    }
    private static func themeColor(_ value: Value?, in theme: LoomTheme) -> LoomColor? {
        guard let value, value != .null else { return nil }
        guard let name = value.asString else { return theme.colorOrNil(ColorRef(value)) }
        return theme.colors[name] ?? (name.hasPrefix("#") ? theme.colorOrNil(ColorRef(value)) : nil)
    }
    private func modalColor(_ value: Value?) -> LoomColor? {
        let theme = chromeScreen.environment.context.theme
        guard let value, value != .null else { return theme.colors["background"] }
        return Self.themeColor(value, in: theme)
    }
    private func applyBarHeight(_ height: CGFloat?) -> Bool {
        guard let interactions, let modal else { return false }
        let height = height ?? CGFloat(meta["buttonHeight"]?.asDouble ?? Double(LoomScreens.defaultButtonHeight(screen: chromeScreenId)))
        expandedBarHeight = height
        guard interactions.height != 0, interactions.height != height else { return false }
        modal.setInteractionHeight(height: height)
        screen.modalBottomInset = interactions.contentFlowsBehind ? height : 0
        pages.forEach { $0.modalBottomInset = screen.modalBottomInset }
        pendingPage?.modalBottomInset = screen.modalBottomInset
        return true
    }
    private var hasHeader: Bool {
        if let header = stateChrome.header { return header }
        if case let .bool(header)? = meta["header"] { return header }
        return leftModalHeader != nil || !screen.defaultBarTitle.isEmpty || meta["titleState"] != nil || meta["subtitle"] != nil || meta["subtitleState"] != nil || meta["rightButton"] != nil
    }
    private func updateHeaderInset() { screen.modalTopInset = hasHeader ? headerContentInset : 0 }
    open var closable: Bool {
        if let page = pages.last, Self.morphs(page), case let .string(slot)? = page.meta["closable"], page.loomView?.runtime.value(of: slot)?.isTruthy == false { return false }
        switch meta["closable"] {
        case let .bool(closable)?: return closable
        case let .string(slot)?: return screen.loomView?.runtime.value(of: slot)?.isTruthy ?? true
        default: return true
        }
    }
    open var modalInteractions: ModalInteractions? { interactions }
    open var hasBorder: Bool { stateChrome.border ?? (meta["border"]?.isTruthy == true) }
    open var headerEdgeOnlyWhenActive: Bool { !keepsHeaderEdgeVisible && pages.isEmpty && interactions?.shadowAsContentMask != false }
    open var isFullScreen: Bool { meta["fullScreen"]?.isTruthy == true }
    open var cornerRadius: CGFloat { isFullScreen ? 0 : LoomSkinHost.cornerRadius(ContainerLayout.metric("modalCorner"), screen: meta["sensitive"]?.isTruthy == true ? nil : screen.screenId) }
    open var chromeScreenId: String? { isFullScreen || meta["sensitive"]?.isTruthy == true ? nil : screen.screenId }
    open var isVisualEffectBackground: Bool { meta["backdrop"]?.asString == "blur" }
    open var background: PlatformColor { meta["dim"]?.isTruthy == false || isVisualEffectBackground ? .clear : PlatformColor(UInt32(ContainerLayout.metric("dimRGB")), ContainerLayout.metric("dim")) }
    open var dynamicSize: Bool { !isFixedSize || fitHeight != nil || windowSizeSlot != nil }
    private var fitHeight: CGFloat? { isFixedSize ? meta["fitHeight"]?.asDouble.map { CGFloat($0) } : nil }
    private var isFixedSize: Bool { meta["size"]?.asString == "fixed" }
    private var windowSizeSlot: String? { isFixedSize ? meta["sizeToWindow"]?.asString : nil }
    private func documentSize(forWindow window: NSSize, slot: String) -> NSSize? {
        guard window.width > 0, window.height > 0, let view = screen.loomView else { return nil }
        view.handle("windowSize", [.double(Double(window.width)), .double(Double(window.height))])
        guard case let .list(values)? = view.runtime.value(of: slot), values.count == 2,
              let width = values[0].asDouble, let height = values[1].asDouble, width > 0, height > 0 else { return nil }
        return NSMakeSize(CGFloat(width), CGFloat(height))
    }
    private func updateStateWidth() -> Bool {
        guard let slot = meta["modalWidthState"]?.asString, let value = screen.loomView?.runtime.value(of: slot)?.asDouble, value.isFinite, value > 0 else { return false }
        let width = isFixedSize ? CGFloat(value) : max(Self.minimumWidth, CGFloat(value))
        guard width != screen._frameRect.width else { return false }
        screen._frameRect.size.width = width
        return true
    }
    open var responderPriority: HandlerPriority { meta["priority"]?.asString == "supreme" ? .supreme : .modal }
    open var shouldCloseAllTheSameModals: Bool { false }
    open var containerBackground: PlatformColor {
        guard let color = modalColor(stateChrome.background ?? chromeMeta["modalBackground"]).map { PlatformColor($0) }, color.alphaComponent > 0 else { return .clear }
        return color
    }
    private var documentListBackground: PlatformColor? {
        guard let value = stateChrome.listBackground ?? chromeMeta["modalListBackground"], value != .null else { return nil }
        return value.asString == "clear" ? .clear : modalColor(value).map { PlatformColor($0) }
    }
    private var reservedHeight: CGFloat { 130 + (modalInteractions?.height ?? 0) }
    private var buttonlessHeaderGap: CGFloat {
        headerEdgeOnlyWhenActive && modalInteractions == nil && (screen.modalTopInset > 0 || hasHeader) ? max(0, 56 - screen.modalTopInset) : 0
    }
    private func contentHeight(available: CGFloat) -> CGFloat {
        if pages.isEmpty, let fixed = meta["fixedHeight"]?.asDouble { return min(available - reservedHeight, CGFloat(fixed)) }
        if pages.isEmpty, let height = metaContentHeight(available: available) { return height }
        return min(min(available - reservedHeight, 900), currentPage.listHeight - buttonlessHeaderGap)
    }
    func metaContentHeight(available: CGFloat) -> CGFloat? {
        let maximum = Self.inset(meta["maxHeight"])
        let inset = Self.inset(meta["windowHeightInset"])
        let minimum = Self.inset(meta["minHeight"])
        guard maximum != nil || inset != nil || minimum != nil else { return nil }
        return min(max(currentPage.listHeight, minimum ?? 0), min(maximum ?? .greatestFiniteMagnitude, max(1, available - (inset ?? reservedHeight))))
    }
    open func modalMeasure(_ size: NSSize) {
        if let slot = windowSizeSlot {
            if let fitted = documentSize(forWindow: modal?.window.contentHost?.frame.size ?? size, slot: slot), fitted != screen._frameRect.size {
                screen._frameRect.size = fitted
                modal?.resize(to: fitted, animated: false)
            }
            return
        }
        if let fitHeight {
            let height = max(CGFloat(meta["height"]?.asDouble ?? 0), min(size.height - 100, fitHeight))
            screen._frameRect.size.height = height
            modal?.resize(to: NSMakeSize(screen._frameRect.width, height), animated: false)
            return
        }
        guard !isFixedSize else { return }
        lastContentHeight = currentPage.listHeight
        modal?.resize(to: NSMakeSize(contentWidth(available: size.width), contentHeight(available: size.height)), animated: false)
    }
    open func updateSize(_ animated: Bool) {
        guard !isFixedSize, let contentSize = modal?.window.contentHost?.frame.size else { return }
        modal?.resize(to: NSMakeSize(contentWidth(available: contentSize.width), contentHeight(available: contentSize.height)), animated: animated)
    }
    private func contentWidth(available: CGFloat) -> CGFloat {
        let inset = CGFloat(meta["horizontalInset"]?.asDouble ?? 0)
        let width = Self.morphs(currentPage) ? (currentPage.meta["width"]?.asDouble).map { CGFloat($0) } ?? screen._frameRect.width : screen._frameRect.width
        return max(Self.minimumWidth, min(width, max(available - inset, inset > 0 ? Self.minimumWidth : 330)))
    }
    static func morphs(_ page: LoomScreenController) -> Bool { page.meta["pageTransition"]?.asString == "morph" }
    public var modalTheme: ModalTheme {
        if let chromeTheme { return chromeTheme }
        if meta["chromeBackground"] == "card" { return .init(background: activeTheme.colors.background, listBackground: activeTheme.colors.background) }
        let list = documentListBackground
        guard presentation != nil || hidesInactiveHeaderTitle else { return list.map { .init(listBackground: $0) } ?? ModalTheme() }
        let colors = activeTheme.colors
        return .init(text: colors.text, grayText: colors.grayText, background: .clear, border: .clear, accent: colors.accent, listBackground: list ?? colors.listBackground, hideUnactiveText: hidesInactiveHeaderTitle)
    }
    open func updateLocalizationAndTheme(theme: PresentationTheme) {
        let theme = presentation ?? theme
        let language = appAppearance.language
        if appliedTheme === theme, appliedLanguage === language { return }
        appliedTheme = theme
        appliedLanguage = language
        screen.updateLocalizationAndTheme(theme: theme)
        let telegramTheme = theme as? TelegramPresentationTheme
        for page in pages {
            if page.usesDefaultBackModalHeader, let existing = page.leftModalHeader, let telegramTheme {
                page.leftModalHeader = ModalHeaderData(title: existing.title, image: telegramTheme.icons[.chatNavigationBack], handler: existing.handler, isCloseButton: existing.isCloseButton, accessibilityLabel: existing.accessibilityLabel)
            }
            page.updateLocalizationAndTheme(theme: theme)
        }
        if installsDefaultCloseButton, let existing = leftModalHeader, let telegramTheme {
            leftModalHeader = ModalHeaderData(title: existing.title, image: telegramTheme.icons[.modalClose], handler: existing.handler, isCloseButton: existing.isCloseButton, accessibilityLabel: existing.accessibilityLabel)
        }
        appliedHeader = nil
        appliedRight = nil
        modal?.updateLocalizationAndTheme(theme: theme)
        appliedButton = nil
        applyButtonState()
        applyHeaderState()
        onAppear?(self)
    }
}
