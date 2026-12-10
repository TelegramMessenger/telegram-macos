import Cocoa
import LoomCore
import LoomUI
import TGUIKit
import SwiftSignalKit
import TelegramTheme

open class LoomModalController: ModalViewController, LoomPageHost, ModalDefaultButtonProviding {
    public static let contentTopInset: CGFloat = 46
    public let screen: LoomScreenController
    private let interactions: ModalInteractions?
    private var keepsHeaderEdgeVisible = false
    var hidesInactiveHeaderTitle = false
    public var leftModalHeader: ModalHeaderData? {
        didSet { updateHeaderInset() }
    }
    public var meta: LoomRecord {
        didSet {
            appliedHeader = nil
            updateHeaderInset()
        }
    }
    public var onAppear: ((LoomModalController) -> Void)?
    public var measureContentHeight: ((_ availableHeight: CGFloat, _ scrollContentHeight: CGFloat) -> CGFloat)?
    private var pages: [LoomScreenController] = []
    private var pendingPage: LoomScreenController?
    private var pageReadiness: MetaDisposable?
    public var currentPage: LoomScreenController { pages.last ?? screen }
    open var usesActivePageChrome: Bool { false }
    public var usesLoomPresentationSurface = false
    public var usesLoomStandardChrome = false

    open override func makeModalHeaderCaption() -> ModalHeaderCaption? {
        LoomModalHeaderCaptionView(frame: .zero)
    }

    public final func makeDefaultModalButton(isCancel _: Bool) -> TextButton {
        let caption = LoomAttributedText(frame: NSMakeRect(0, 0, 16, 14), alignment: .center, usesNativeFontSmoothing: true)
        var renderedTitle: (text: NSAttributedString, scale: CGFloat)?
        return TextButton(titleView: caption, updateTitle: { text in
            let scale = System.backingScale
            guard renderedTitle?.text != text || renderedTitle?.scale != scale else { return }
            renderedTitle = (text, scale)
            let filter = PresentationTheme.current.contentFilter
            caption.setContentFilter(filter.isIdentity ? nil : LoomHostTextContentFilter(id: filter, applyBGRA: filter.applyBGRA))
            caption.update(text, width: .greatestFiniteMagnitude, lineLimit: 1)
        }, makeSubtextView: {
            let caption = LoomModalHeaderCaptionView(frame: .zero)
            caption.isEventLess = true
            return (caption, { text in
                caption.update(text, lineLimit: 1, alignment: .center)
                caption.measure(width: .greatestFiniteMagnitude)
            })
        })
    }

    open override func makeModalPresentationSurface(in parent: NSView, borderColor: NSColor?, inset: CGFloat) -> ModalPresentationSurface? {
        guard usesLoomPresentationSurface else { return nil }
        let surface = makeControllerSurface(size: bounds.size, in: parent, borderColor: borderColor, inset: inset)
        return ModalPresentationSurface(
            rootView: surface,
            containerView: surface.containerView,
            clippedContainerView: surface.clippedContainerView,
            resize: surface.resizeControllerSurface
        )
    }

    open override func makeModalPresentationSurface(in parent: NSView, borderColor: NSColor?, inset: CGFloat, chrome: ModalStandardChrome) -> ModalPresentationSurface? {
        guard usesLoomStandardChrome, buttonState == ButtonState(), let interactions,
              let footerDocument = try? LoomScreenSource.bundled(id: "inputdata.modal.footer", bundle: .module).bundledDocument() else {
            return nil
        }
        let headerDocument: Document?
        if chrome.headerHeight > 0 {
            guard let document = try? LoomScreenSource.bundled(id: "inputdata.modal.header", bundle: .module).bundledDocument() else {
                return nil
            }
            headerDocument = document
        } else {
            headerDocument = nil
        }
        let surface = makeControllerSurface(size: chrome.size, in: parent, borderColor: borderColor, inset: inset)
        return LoomStandardModalChrome.make(
            on: surface,
            chrome: chrome,
            headerDocument: headerDocument,
            footerDocument: footerDocument,
            title: modalHeader?.center?.title ?? "",
            acceptTitle: interactions.acceptTitle,
            context: standardChromeContext(),
            update: { [weak self] in
                guard let self else { return nil }
                return (self.standardChromeContext(), self.modalHeader?.center?.title ?? "", interactions.acceptTitle)
            }
        )
    }

    private func standardChromeContext() -> LoomUIContext {
        var context = chromeScreen.environment.context
        let colors = activeTheme.colors
        context.theme.colors["accentText"] = (colors.accent.lightness > 0.8 ? NSColor.black : .white).cgColor
        context.theme.colors["background"] = colors.listBackground.cgColor
        return context
    }

    private func makeControllerSurface(size: NSSize, in parent: NSView, borderColor: NSColor?, inset: CGFloat) -> LoomModalView {
        let style = LoomModalView.Style(
            dim: background.cgColor,
            background: containerBackground.cgColor,
            border: borderColor?.cgColor,
            cornerRadius: cornerRadius,
            inset: inset,
            closable: false
        )
        let surface = LoomModalView.makeControllerSurface(view, size: size, in: parent, style: style)
        surface.onBackgroundClick = { [weak self] in self?.modalBackgroundClick() }
        return surface
    }
    open var headerContentInset: CGFloat {
        let inset: Double
        switch meta["headerContentInset"] {
        case let .int(value)?: inset = Double(value)
        case let .double(value)?: inset = value
        default: return Self.contentTopInset
        }
        return inset.isFinite && inset >= 0 ? CGFloat(inset) : Self.contentTopInset
    }
    private var chromeScreen: LoomScreenController { usesActivePageChrome ? currentPage : screen }
    private var chromeMeta: LoomRecord { chromeScreen === screen ? meta : chromeScreen.meta }
    private var acceptsPages = true
    private var isDismissing = false
    private let appearanceDisposable = MetaDisposable()
    private var appliedThemeAndLanguage: (theme: ObjectIdentifier, language: ObjectIdentifier)?
    private var appliedAppearance: Appearance?
    public var presentation: TelegramPresentationTheme?
    private var activeTheme: TelegramPresentationTheme { presentation ?? theme }

    public func installCloseButton(presentation: TelegramPresentationTheme? = nil) {
        leftModalHeader = ModalHeaderData(image: (presentation ?? theme).icons.modalClose, handler: { [weak self] in
            guard let self, !screen.handle("closeButton") else { return }
            close()
        })
    }

    open override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        acceptsPages = true
        closeSameScreens()
        if pages.isEmpty, meta["headerActive"]?.isTruthy == true {
            modal?.makeHeaderState(state: headerState(for: nil), animated: false)
        }
        currentPage.viewWillAppear(animated)
        prepareButton()
    }

    private func prepareButton() {
        guard !buttonReady else { return }
        buttonReady = true
        applyButtonShadow()
        applyButtonState()
    }

    private func closeSameScreens() {
        guard meta["single"]?.isTruthy == true, let id = screen.screenId, let window = modal?.window else { return }
        for case let other as LoomModalController in activeModalControllers(for: window) where other !== self && other.screen.screenId == id {
            other.modal?.close()
        }
    }

    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        currentPage.viewDidAppear(animated)
        if hasHeader || interactions != nil {
            let state = headerState(for: currentPage.loomView?.firstScroll())
            if !keepsHeaderEdgeVisible || isFixedSize || interactions != nil || state == .active {
                modal?.makeHeaderState(state: state, animated: false)
            }
        }
        prepareButton()
        applyHeaderState()
        guard let onAppear else { return }
        onAppear(self)
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.onAppear?(self)
        }
    }

    open override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        acceptsPages = false
        cancelPendingPage()
        currentPage.viewWillDisappear(animated)
    }

    open override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        currentPage.viewDidDisappear(animated)
        let removed = pages.reversed()
        pages.removeAll()
        for page in removed {
            page.view.removeFromSuperview()
            page.didRemovedFromStack()
        }
        screen.didRemovedFromStack()
    }

    open override func becomeFirstResponder() -> Bool? {
        if currentPage.meta["autoFocus"] == .bool(false) { return false }
        return currentPage.becomeFirstResponder() == true ? true : super.becomeFirstResponder()
    }

    open override func firstResponder() -> NSResponder? {
        return currentPage.firstResponder() ?? super.firstResponder()
    }

    open override var hasNextResponder: Bool { currentPage.hasNextResponder }

    open override func nextResponder() -> NSResponder? { currentPage.nextResponder() }

    open override func returnKeyAction() -> KeyHandlerResult {
        guard pendingPage == nil else { return .invoked }
        if meta["returnKeyPassthrough"]?.isTruthy == true { return .rejected }
        return currentPage.returnKeyAction()
    }

    public func handlePrimary(directInput: Bool = false) {
        guard pendingPage == nil else { return }
        currentPage.handle("primary", directInput: directInput)
    }

    open override func escapeKeyAction() -> KeyHandlerResult {
        guard pendingPage != nil || !pages.isEmpty else {
            if screen.runKey("escape") { return .invoked }
            return super.escapeKeyAction()
        }
        pop(animated: true)
        return .invoked
    }

    open override func close(animationType: ModalAnimationCloseBehaviour = .common) {
        let page = chromeScreen
        if !isDismissing, !page.isFinishing, page.handle("close") {
            return
        }
        page.loomView?.runtime.cancelScheduledActions()
        super.close(animationType: animationType)
    }

    public func closeDirectly(animationType: ModalAnimationCloseBehaviour = .common) {
        isDismissing = true
        close(animationType: animationType)
        isDismissing = false
    }

    public func pushLoomPage(_ page: LoomScreenController) {
        push(page, animated: true)
    }

    public func popLoomPage(_ page: LoomScreenController) {
        guard (pendingPage ?? pages.last) === page else { return }
        pop(animated: true)
    }

    open func push(_ page: LoomScreenController, animated: Bool) {
        guard acceptsPages, page !== screen, pendingPage !== page, !pages.contains(where: { $0 === page }) else { return }
        cancelPendingPage()
        let height = view.frame.height
        pendingPage = page
        page.modal = modal
        page.isModalScreen = true
        page.pageHost = self
        page.modalTopInset = headerContentInset
        page.modalBottomInset = screen.modalBottomInset
        page._frameRect = NSMakeRect(0, 0, frame.width, height)
        page.loadViewIfNeeded(page._frameRect)
        guard pendingPage === page else { return }
        page.view.frame = NSMakeRect(frame.width, 0, frame.width, height)
        page.view.autoresizingMask = [.width, .height]
        view.addSubview(page.view)
        page.onContentHeight = { [weak self, weak page] _ in
            guard let self, let page, self.currentPage === page else { return }
            self.updateSize(true)
        }
        let readiness = MetaDisposable()
        pageReadiness = readiness
        readiness.set((page.ready.get()
        |> filter { $0 }
        |> take(1)
        |> timeout(0.5, queue: .mainQueue(), alternate: .single(true))
        |> deliverOnMainQueue).start(next: { [weak self, weak page] _ in
            guard let self, let page, self.pendingPage === page else { return }
            self.pendingPage = nil
            self.pageReadiness?.dispose()
            self.pageReadiness = nil
            let previous = self.currentPage
            self.pages.append(page)
            previous.viewWillDisappear(animated)
            page.viewWillAppear(animated)
            let width = self.frame.width
            page.view.frame = NSMakeRect(0, 0, width, self.view.frame.height)
            if animated {
                page.view.layer?.animatePosition(from: NSMakePoint(width / 3 * 2, 0), to: NSZeroPoint, duration: 0.35, timingFunction: .spring)
                let content = previous.loomView.map { $0 as NSView } ?? previous.view
                content.layer?.animatePosition(from: content.frame.origin, to: NSMakePoint(content.frame.minX - width / 3, content.frame.minY), duration: 0.35, timingFunction: .spring)
            }
            self.updateSize(animated)
            self.resetPageChrome()
            self.modal?.updateHeader(animated: animated)
            self.modal?.updateLocalizationAndTheme(theme: self.activeTheme)
            self.modal?.makeHeaderState(state: self.headerState(for: page.loomView?.firstScroll()), animated: false)
            previous.viewDidDisappear(animated)
            page.viewDidAppear(animated)
            if let responder = page.firstResponder() {
                _ = self.window?.makeFirstResponder(responder)
            }
            delay(0.25, closure: { [weak self] in
                self?.updateSize(false)
            })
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
        if pendingPage != nil {
            cancelPendingPage()
            return
        }
        guard let page = pages.popLast() else { return }
        let previous = currentPage
        page.viewWillDisappear(animated)
        previous.viewWillAppear(animated)
        let width = frame.width
        let pageView = page.view
        pageView.frame = NSMakeRect(0, 0, width, view.frame.height)
        let transition = animated ? ContainedViewLayoutTransition.animated(duration: 0.35, curve: .spring) : .immediate
        let rect = NSMakeRect(width, 0, width, view.frame.height)
        transition.updateFrame(view: pageView, frame: rect, completion: { _ in
            withExtendedLifetime(page) {
                pageView.removeFromSuperview()
            }
        })
        if animated {
            let content = previous.loomView.map { $0 as NSView } ?? previous.view
            content.layer?.animatePosition(from: NSMakePoint(content.frame.minX - width / 3, content.frame.minY), to: content.frame.origin, duration: 0.35, timingFunction: .spring)
        }
        updateSize(animated)
        resetPageChrome()
        modal?.updateHeader(animated: animated)
        modal?.updateLocalizationAndTheme(theme: activeTheme)
        delay(0.25, closure: { [weak self] in
            self?.updateSize(false)
        })
        modal?.makeHeaderState(state: headerState(for: previous.loomView?.firstScroll()), animated: true)
        page.viewDidDisappear(animated)
        page.didRemovedFromStack()
        previous.viewDidAppear(animated)
        if let responder = previous.firstResponder() {
            _ = window?.makeFirstResponder(responder)
        }
    }

    open override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
        screen.view.frame = NSRect(origin: .zero, size: size)
        for page in pages {
            page.view.frame = NSRect(origin: .zero, size: size)
        }
        pendingPage?.view.frame = NSMakeRect(size.width, 0, size.width, size.height)
    }
    private var lastContentHeight: CGFloat = 0

    public init(_ screen: LoomScreenController, modalInteractions: ModalInteractions? = nil, size: NSSize = NSMakeSize(340, 300)) {
        self.screen = screen
        self.interactions = modalInteractions
        self.meta = screen.meta
        screen.isModalScreen = true
        screen.modalBottomInset = modalInteractions.map { $0.contentFlowsBehind ? $0.height : 0 } ?? 0
        let width = screen.meta["size"]?.asString == "fixed" ? size.width : max(LoomModalController.minimumWidth, size.width)
        screen._frameRect = NSMakeRect(0, 0, width, size.height)
        super.init(frame: screen._frameRect)
        screen.hostModal = self
        screen.pageHost = self
        updateHeaderInset()
        if isFixedSize { bar = .init(height: 0) }
    }

    public convenience init(_ screen: LoomScreenController, modalInteractions: ModalInteractions? = nil, size: NSSize = NSMakeSize(340, 300), keepsHeaderEdgeVisible: Bool) {
        self.init(screen, modalInteractions: modalInteractions, size: size)
        self.keepsHeaderEdgeVisible = keepsHeaderEdgeVisible
    }

    #if DEBUG
    func applyLiveMeta(from previous: LoomRecord) {
        let overrides = Dictionary(uniqueKeysWithValues: meta.filter { previous[$0.key] != $0.value })
        meta = screen.meta.merging(overrides) { $1 }
        if let width = meta["width"]?.asDouble {
            screen._frameRect.size.width = isFixedSize ? CGFloat(width) : max(Self.minimumWidth, CGFloat(width))
        }
        if isFixedSize, let height = meta["height"]?.asDouble {
            screen._frameRect.size.height = CGFloat(height)
            modal?.resize(with: screen._frameRect.size, animated: true)
        } else {
            updateSize(true)
        }
        if let key = meta["button"]?.asString, let oldKey = previous["button"]?.asString,
           let interactions, interactions.acceptTitle == screen.localize(oldKey) {
            interactions.acceptTitle = screen.localize(key)
            interactions.updateDone { $0.set(text: interactions.acceptTitle, for: .Normal) }
        }
    }
    #endif

    open override func viewDidLoad() {
        super.viewDidLoad()
        screen.view.frame = bounds
        screen.view.autoresizingMask = [.width, .height]
        view.addSubview(screen.view)
        screen.onContentHeight = { [weak self] height in
            guard let self = self, height != self.lastContentHeight else { return }
            self.lastContentHeight = height
            self.updateSize(true)
        }
        ready.set(screen.ready.get())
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
        appearanceDisposable.dispose()
        pageReadiness?.dispose()
    }

    private struct ButtonState: Equatable {
        var title: String?
        var subtitle: String?
        var enabled = true
        var destructive = false
        var loading = false
        var hidden = false
        var collapsed: Bool?
        var image = ""
        var imageInset: CGFloat = 0
    }

    private lazy var expandedBarHeight: CGFloat = interactions.flatMap { $0.height > 0 ? $0.height : nil } ?? 60

    private var appliedButton: ButtonState? = ButtonState()
    private var buttonReady = false

    func screenChromeDidUpdate(_ page: LoomScreenController) {
        guard page === chromeScreen else { return }
        applyButtonState()
        applyHeaderState()
    }

    private func resetPageChrome() {
        guard usesActivePageChrome else { return }
        appliedHeader = nil
        appliedRight = nil
        applyButtonState(force: true)
    }

    private var buttonState: ButtonState {
        let meta = chromeMeta
        var state = ButtonState(destructive: meta["buttonStyle"]?.asString == "destructive")
        let runtime = chromeScreen.loomView?.runtime
        if let slot = meta["buttonState"]?.asString, case let .record(r)? = runtime?.value(of: slot) {
            state.title = r["title"]?.asString
            if let subtitle = r["subtitle"]?.asString, !subtitle.isEmpty { state.subtitle = subtitle }
            if let enabled = r["enabled"] { state.enabled = enabled.isTruthy }
            if let destructive = r["destructive"] { state.destructive = destructive.isTruthy }
            if let loading = r["loading"] { state.loading = loading.isTruthy }
            if let hidden = r["hidden"] { state.hidden = hidden.isTruthy }
            if let collapsed = r["collapsed"] { state.collapsed = collapsed.isTruthy }
            if let image = r["image"]?.asString { state.image = image }
            if let inset = r["imageInset"]?.asDouble { state.imageInset = CGFloat(inset) }
        }
        if let slot = meta["buttonEnabled"]?.asString, let enabled = runtime?.value(of: slot) {
            state.enabled = enabled.isTruthy
        }
        if usesActivePageChrome, state.title == nil {
            state.title = meta["button"]?.asString
        }
        return state
    }

    private static let buttonShadow: NSShadow = {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        shadow.shadowBlurRadius = 8
        return shadow
    }()

    private func applyButtonShadow() {
        guard meta["buttonShadow"]?.isTruthy == true, let interactions = interactions else { return }
        interactions.updateDone { button in
            if button.shadow !== LoomModalController.buttonShadow {
                button.shadow = LoomModalController.buttonShadow
            }
        }
    }

    private func applyButtonState(force: Bool = false) {
        guard buttonReady, let interactions = interactions else { return }
        let state = buttonState
        let page = chromeScreen
        let decorate = page.decoratePrimaryButton
        guard force || state != appliedButton else {
            if let decorate { interactions.updateDone(decorate) }
            return
        }
        let previous = appliedButton
        appliedButton = state
        if !force, decorate == nil, var unchanged = previous, unchanged.enabled != state.enabled {
            unchanged.enabled = state.enabled
            if unchanged == state {
                interactions.updateEnables(state.enabled)
                return
            }
        }
        let colors = page.environment.context.theme.colors
        let title = state.title.map { page.localize($0) }
        let image = state.image.isEmpty ? nil : page.environment.context.theme.images?(state.image)
        let progressColor = activeTheme.colors.underSelectedColor
        if let collapsed = state.collapsed, collapsed != (interactions.height == 0) {
            modal?.setInteractionHeight(height: collapsed ? 0 : expandedBarHeight, animated: false)
            updateSize(true)
        }
        if let title { interactions.acceptTitle = title }
        interactions.updateDone { button in
            button.isHidden = state.hidden
            button.isEnabled = state.enabled
            if state.loading {
                button.set(text: "", for: .Normal)
            } else if title != nil || previous?.loading == true {
                button.set(text: interactions.acceptTitle, for: .Normal)
            }
            if state.loading {
                if previous?.subtitle != nil { button.set(subtext: nil, for: .Normal) }
            } else if state.subtitle != previous?.subtitle || previous?.loading == true {
                button.set(subtext: state.subtitle, for: .Normal)
            }
            if state.loading != (previous?.loading ?? false) {
                button.subviews.first(where: { $0 is ProgressIndicator })?.removeFromSuperview()
                button.userInteractionEnabled = !state.loading
                if state.loading {
                    let indicator = ProgressIndicator(frame: NSMakeRect(0, 0, 20, 20))
                    indicator.progressColor = progressColor
                    button.addSubview(indicator)
                    indicator.center()
                }
            }
            if state.destructive, let red = colors["red"].flatMap({ NSColor(cgColor: $0) }) {
                button.set(background: red, for: .Normal)
            } else if previous?.destructive == true {
                button.set(background: .clear, for: .Normal)
            }
            if let image {
                button.set(image: image, for: .Normal)
                button.autohighlight = false
                button.buttonImageInset = state.imageInset
            } else if previous.map({ !$0.image.isEmpty }) == true {
                button.removeImage(for: .Normal)
                button.autohighlight = true
                button.buttonImageInset = 6
            }
            button.apply(state: .Normal)
            decorate?(button)
        }
    }

    private struct HeaderState: Equatable {
        var title: String?
        var subtitle: String?
        var right: Value?
    }

    private var appliedHeader: HeaderState?
    private var appliedRight: (spec: Value, data: ModalHeaderData?)?

    private var currentTitle: String {
        let page = chromeScreen
        if let slot = chromeMeta["titleState"]?.asString,
           let key = page.loomView?.runtime.value(of: slot)?.asString, !key.isEmpty {
            return page.localize(key)
        }
        return page.defaultBarTitle
    }

    private var currentSubtitle: String? {
        let page = chromeScreen
        if let slot = chromeMeta["subtitleState"]?.asString {
            guard let text = page.loomView?.runtime.value(of: slot)?.asString, !text.isEmpty else { return nil }
            return text
        }
        return chromeMeta["subtitle"]?.asString.map { page.localize($0) }
    }

    private var rightButtonSpec: Value? {
        guard let slot = chromeMeta["rightButton"]?.asString else { return nil }
        let page = chromeScreen
        return page.loomView?.runtime.value(of: slot) ?? page.document.state.first { $0.name == slot }?.initial
    }

    private var rightHeader: ModalHeaderData? {
        guard let spec = rightButtonSpec else { return nil }
        if let applied = appliedRight, applied.spec == spec { return applied.data }
        let page = chromeScreen
        let data: ModalHeaderData?
        if case let .record(r) = spec, r["hidden"]?.isTruthy != true, let image = r["image"].flatMap({ page.environment.context.theme.images?($0.text) }) {
            data = ModalHeaderData(image: image, handler: { [weak self] in
                self?.rightButtonClicked()
            }, isCloseButton: r["plain"]?.isTruthy != true, accessibilityLabel: r["label"].map { page.localize($0.text) })
        } else {
            data = nil
        }
        appliedRight = (spec, data)
        return data
    }

    private func rightButtonClicked() {
        var anchor: NSView?
        if let event = NSApp.currentEvent, let window = event.window, let content = window.contentView {
            anchor = content.hitTest(content.convert(event.locationInWindow, from: nil))
            while let view = anchor, !(view is Control) { anchor = view.superview }
        }
        chromeScreen.handleAnchored("rightButton", to: anchor)
    }

    private func applyHeaderState() {
        let page = chromeScreen
        let meta = chromeMeta
        guard meta["titleState"] != nil || meta["subtitleState"] != nil || meta["rightButton"] != nil else { return }
        let state = HeaderState(
            title: meta["titleState"]?.asString.flatMap { page.loomView?.runtime.value(of: $0)?.asString },
            subtitle: meta["subtitleState"]?.asString.flatMap { page.loomView?.runtime.value(of: $0)?.asString },
            right: rightButtonSpec
        )
        guard state != appliedHeader else { return }
        appliedHeader = state
        modal?.updateHeader(animated: false)
    }

    open override var modalHeader: (left: ModalHeaderData?, center: ModalHeaderData?, right: ModalHeaderData?)? {
        if let page = pages.last {
            let center = usesActivePageChrome ? ModalHeaderData(title: currentTitle, subtitle: currentSubtitle) : ModalHeaderData(title: page.defaultBarTitle)
            return (left: page.leftModalHeader, center: page.centerModalHeader ?? center, right: page.rightModalHeader ?? (usesActivePageChrome ? rightHeader : nil))
        }
        guard hasHeader else { return nil }
        return (left: leftModalHeader, center: ModalHeaderData(title: currentTitle, subtitle: currentSubtitle), right: rightHeader)
    }

    func screenDidScroll(_ page: LoomScreenController, scroll: Element) {
        guard let modal, currentPage === page, modalHeader != nil || interactions != nil,
              page.loomView?.firstScroll() === scroll else { return }
        modal.makeHeaderState(state: headerState(for: scroll), animated: true)
    }

    private func headerState(for scroll: Element?) -> ModalHeaderActiveState {
        if pages.isEmpty, case .bool(false)? = meta["headerEdge"] { return .normal }
        let usesContentMask = !contentBelowBackground && interactions?.shadowAsContentMask != false && interactions?.contentFlowsBehind != false
        let offset = scroll.map { $0.scrollOffset.y - (usesContentMask ? $0.contentInsetTop : 0) } ?? 0
        return offset > 0 || (pages.isEmpty && meta["headerActive"]?.isTruthy == true) ? .active : .normal
    }

    private var hasHeader: Bool {
        if case let .bool(header)? = meta["header"] { return header }
        return leftModalHeader != nil || !screen.defaultBarTitle.isEmpty || meta["titleState"] != nil || meta["subtitle"] != nil || meta["subtitleState"] != nil || meta["rightButton"] != nil
    }

    private func updateHeaderInset() {
        screen.modalTopInset = hasHeader ? headerContentInset : 0
    }

    open override var closable: Bool {
        switch meta["closable"] {
        case let .bool(closable)?: return closable
        case let .string(slot)?: return screen.loomView?.runtime.value(of: slot)?.isTruthy ?? true
        default: return true
        }
    }

    open override var modalInteractions: ModalInteractions? { interactions }
    open override var hasBorder: Bool { meta["border"]?.isTruthy == true }
    open override var headerEdgeOnlyWhenActive: Bool { !keepsHeaderEdgeVisible && pages.isEmpty && interactions?.shadowAsContentMask != false }
    open override var isFullScreen: Bool { meta["fullScreen"]?.isTruthy == true }
    open override var cornerRadius: CGFloat { isFullScreen ? 0 : super.cornerRadius }
    open override var isVisualEffectBackground: Bool { meta["backdrop"]?.asString == "blur" }
    open override var background: NSColor { meta["dim"]?.isTruthy == false || isVisualEffectBackground ? .clear : super.background }
    open override var dynamicSize: Bool { !isFixedSize || fitHeight != nil }

    private var fitHeight: CGFloat? { isFixedSize ? meta["fitHeight"]?.asDouble.map { CGFloat($0) } : nil }

    private var isFixedSize: Bool { meta["size"]?.asString == "fixed" }

    static let minimumWidth: CGFloat = 280
    open override var handleEvents: Bool { true }
    open override var responderPriority: HandlerPriority { meta["priority"]?.asString == "supreme" ? .supreme : super.responderPriority }
    open override var shouldCloseAllTheSameModals: Bool { false }

    open override var containerBackground: NSColor {
        chromeScreen.environment.context.theme.colors[chromeMeta["modalBackground"]?.asString ?? "background"].flatMap { NSColor(cgColor: $0) } ?? .clear
    }

    private var reservedHeight: CGFloat { 130 + (modalInteractions?.height ?? 0) }

    private var buttonlessHeaderGap: CGFloat {
        headerEdgeOnlyWhenActive && modalInteractions == nil && (screen.modalTopInset > 0 || hasHeader) ? max(0, 56 - screen.modalTopInset) : 0
    }

    private func contentHeight(available: CGFloat) -> CGFloat {
        if pages.isEmpty, let fixed = meta["fixedHeight"]?.asDouble {
            return min(available - reservedHeight, CGFloat(fixed))
        }
        if pages.isEmpty, let measureContentHeight {
            return measureContentHeight(available, currentPage.listHeight)
        }
        return min(min(available - reservedHeight, 900), currentPage.listHeight - buttonlessHeaderGap)
    }

    open override func measure(size: NSSize) {
        if let fitHeight {
            let minimum = CGFloat(meta["height"]?.asDouble ?? 0)
            let height = max(minimum, min(size.height - 100, fitHeight))
            screen._frameRect.size.height = height
            modal?.resize(with: NSMakeSize(screen._frameRect.width, height), animated: false)
            return
        }
        guard !isFixedSize else { return }
        let height = contentHeight(available: size.height)
        modal?.resize(with: NSMakeSize(contentWidth(available: size.width), height), animated: false)
    }

    open func updateSize(_ animated: Bool) {
        guard !isFixedSize else { return }
        guard let contentSize = modal?.window.contentView?.frame.size else { return }
        let height = contentHeight(available: contentSize.height)
        modal?.resize(with: NSMakeSize(contentWidth(available: contentSize.width), height), animated: animated)
    }

    private func contentWidth(available: CGFloat) -> CGFloat {
        let inset = CGFloat(meta["horizontalInset"]?.asDouble ?? 0)
        let minimum = inset > 0 ? Self.minimumWidth : 330
        return max(Self.minimumWidth, min(screen._frameRect.width, max(available - inset, minimum)))
    }

    open override var modalTheme: ModalViewController.Theme {
        guard presentation != nil || hidesInactiveHeaderTitle else { return super.modalTheme }
        let colors = activeTheme.colors
        return .init(text: colors.text, grayText: colors.grayText, background: .clear, border: .clear, accent: colors.accent, grayForeground: colors.grayBackground, activeBackground: colors.background, activeBorder: colors.border, listBackground: colors.listBackground, hideUnactiveText: hidesInactiveHeaderTitle)
    }

    open override func updateLocalizationAndTheme(theme: PresentationTheme) {
        let theme = presentation ?? theme
        let applied = (theme: ObjectIdentifier(theme), language: ObjectIdentifier(appAppearance.language))
        if let last = appliedThemeAndLanguage, last == applied { return }
        appliedThemeAndLanguage = applied
        super.updateLocalizationAndTheme(theme: theme)
        screen.updateLocalizationAndTheme(theme: theme)
        pages.forEach { $0.updateLocalizationAndTheme(theme: theme) }
        modal?.updateLocalizationAndTheme(theme: theme)
        if appliedButton != ButtonState() { appliedButton = nil }
        applyButtonState()
        appliedHeader = nil
        appliedRight = nil
        applyHeaderState()
        onAppear?(self)
    }
}
