import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCore
import TGUIKit

protocol InstantPageStackArticle: AnyObject {
    var stackIdentifier: String { get }
    var stackWebPageId: MediaId { get }
    var stackWindowTitle: String { get }
    var websiteName: String? { get }
    var stackURL: String? { get }
    var stackIsScrolled: Bool { get }
    var stackProgress: Signal<CGFloat, NoError> { get }
    func stackObserveScroll(_ handler: ((Bool) -> Void)?)
}

protocol InstantPageStackController: AnyObject {
    var stackReady: Signal<Bool, NoError> { get }
    var stackHostedView: NSView { get }
    var stackIsInWindow: Bool { get }
    func stackPrepare(size: NSSize)
    func stackWillAppear(_ animated: Bool)
    func stackDidAppear(_ animated: Bool)
    func stackWillDisappear(_ animated: Bool)
    func stackDidDisappear(_ animated: Bool)
    func stackRemoved()
    func stackBecomeFirstResponder()
}

extension InstantPageArticle: InstantPageStackArticle {
    var stackIdentifier: String {
        InstantPageStack.identifier(self)
    }

    var stackWebPageId: MediaId {
        webPage.webpageId
    }

    var stackWindowTitle: String {
        windowTitle
    }

    var stackURL: String? {
        guard case let .Loaded(content) = webPage.content, !content.url.isEmpty else { return nil }
        return content.url
    }

    var stackIsScrolled: Bool {
        isScrolled
    }

    var stackProgress: Signal<CGFloat, NoError> {
        progressSignal
    }

    func stackObserveScroll(_ handler: ((Bool) -> Void)?) {
        guard let handler else {
            pageDidScrolled = nil
            return
        }
        pageDidScrolled = { scroll in
            handler(scroll.position.rect.minY > scroll.documentSize.height)
        }
    }
}

extension LoomScreenController: InstantPageStackController {
    var stackReady: Signal<Bool, NoError> {
        ready.get()
    }

    var stackHostedView: NSView {
        view
    }

    var stackIsInWindow: Bool {
        isLoaded() && view.window != nil
    }

    func stackPrepare(size: NSSize) {
        guard !isLoaded() else { return }
        _frameRect = NSRect(origin: .zero, size: size)
        loadViewIfNeeded()
    }

    func stackWillAppear(_ animated: Bool) {
        viewWillAppear(animated)
    }

    func stackDidAppear(_ animated: Bool) {
        viewDidAppear(animated)
    }

    func stackWillDisappear(_ animated: Bool) {
        viewWillDisappear(animated)
    }

    func stackDidDisappear(_ animated: Bool) {
        viewDidDisappear(animated)
    }

    func stackRemoved() {
        didRemovedFromStack()
    }

    func stackBecomeFirstResponder() {
        _ = becomeFirstResponder()
    }
}

final class InstantPageStack {
    final class Page {
        let article: InstantPageStackArticle
        let controller: InstantPageStackController
        fileprivate(set) var key: String

        init(article: InstantPageStackArticle, controller: InstantPageStackController) {
            self.article = article
            self.controller = controller
            self.key = ""
        }
    }

    private enum Side: Int {
        case front
        case behind
        case right
    }

    let reader = ValuePromise<Value>(ignoreRepeated: true)
    let pages = ValuePromise<Value>(ignoreRepeated: true)
    let find = InstantPageFind(projection: InstantPageLoomLibrary.findProjection)
    var onCurrentChanged: ((InstantPageStackArticle) -> Void)?
    var pageSizeProvider: (() -> NSSize)?
    var isRenderIdle: () -> Bool = { true }
    var pageSize = NSSize(width: 720, height: 550)
    weak var window: Window?
    private weak var screen: LoomScreenController?
    private(set) var stack: [Page]
    private var mounted: [(page: Page, side: Side)] = []
    private var values: [String: Value]
    private let slideDuration: TimeInterval
    private let renderFallback: TimeInterval
    private var nextKey = 0
    private var isTransitioning = false
    private var queued: (() -> Void)?
    private var appeared = false
    private var hostDidAppear = false
    private var awaitsInitialAppearance = false
    private var initialAppearanceAnimated = false
    private var renderContinuation: (() -> Void)?
    private var renderFallbackItem: DispatchWorkItem?
    private var settleItem: DispatchWorkItem?
    private var offered: Page?
    private weak var observedArticle: InstantPageStackArticle?
    private let readiness = MetaDisposable()
    private let progress = MetaDisposable()
    private let fullScreen = MetaDisposable()

    init(root: InstantPageStackArticle, controller: InstantPageStackController, values: [String: Value], slideDuration: TimeInterval = 0.4, renderFallback: TimeInterval = 0.1) {
        let page = Page(article: root, controller: controller)
        self.stack = [page]
        self.values = values
        self.slideDuration = slideDuration
        self.renderFallback = renderFallback
        page.key = makeKey()
    }

    deinit {
        readiness.dispose()
        progress.dispose()
        fullScreen.dispose()
        settleItem?.cancel()
        renderFallbackItem?.cancel()
        observedArticle?.stackObserveScroll(nil)
    }

    static func identifier(_ page: InstantPageArticle) -> String {
        let id = page.webPage.webpageId
        return "\(id.namespace):\(id.id)"
    }

    var current: Page? {
        stack.last
    }

    var currentArticle: InstantPageArticle? {
        stack.last?.article as? InstantPageArticle
    }

    var currentPageID: String? {
        stack.last?.article.stackIdentifier
    }

    var currentPageURL: String? {
        stack.last?.article.stackURL
    }

    var canBack: Bool {
        stack.count > 1
    }

    var rootReady: Signal<Bool, NoError> {
        guard let page = stack.first else { return .single(false) }
        prepare(page)
        return page.controller.stackReady
    }

    func page(forWebPage id: MediaId) -> Page? {
        stack.first { $0.article.stackWebPageId == id }
    }

    func attach(_ screen: LoomScreenController, window: Window?) {
        self.screen = screen
        self.window = window
        isRenderIdle = { [weak screen] in
            screen?.loomView?.hasPendingUpdate != true
        }
        screen.onStateUpdate = { [weak self] in
            self?.rendered()
        }
        screen.loomView?.nativesFollowPaintOrder = true
    }

    func start(observing window: Window?) {
        if let page = stack.first {
            prepare(page)
        }
        mounted = settledMount()
        publishPages()
        observeActivePage()
        observeFullScreen(window)
    }

    func observeFullScreen(_ window: Window?) {
        self.window = window
        guard let window else {
            fullScreen.set(nil)
            return
        }
        update(["fullScreen": .bool(window.isFullScreen)])
        fullScreen.set(window.fullScreen.start(next: { [weak self] value in
            self?.update(["fullScreen": .bool(value)])
        }))
    }

    func update(_ changes: [String: Value]) {
        values.merge(changes) { _, new in new }
        reader.set(.record(values))
    }

    func control(forKey key: String) -> LoomNativeControl? {
        guard let page = mounted.first(where: { $0.page.key == key })?.page else { return nil }
        prepare(page)
        return InstantPageStackPageControl(controller: page.controller)
    }

    func viewWillAppear(_ animated: Bool) {
        appeared = true
        guard let page = current else { return }
        prepare(page)
        page.controller.stackWillAppear(animated)
        awaitsInitialAppearance = true
        initialAppearanceAnimated = animated
    }

    func viewDidAppear(_ animated: Bool) {
        hostDidAppear = true
        flushInitialAppearance()
    }

    func viewWillDisappear(_ animated: Bool) {
        awaitsInitialAppearance = false
        hostDidAppear = false
        current?.controller.stackWillDisappear(animated)
    }

    func viewDidDisappear(_ animated: Bool) {
        appeared = false
        current?.controller.stackDidDisappear(animated)
    }

    func stop() {
        readiness.set(nil)
        settleItem?.cancel()
        settleItem = nil
        renderFallbackItem?.cancel()
        renderFallbackItem = nil
        renderContinuation = nil
        queued = nil
        offered = nil
        screen?.onStateUpdate = nil
        progress.set(nil)
        fullScreen.set(nil)
        observedArticle?.stackObserveScroll(nil)
        observedArticle = nil
        find.close()
    }

    func offer(_ page: InstantPageArticle, open: (String) -> Void) {
        guard let controller = InstantPageViewController(page.context, url: page.url, webPage: page.webPage, message: page.message, anchor: page.initialAnchor, article: page) else { return }
        offered = Page(article: page, controller: controller)
        open(Self.identifier(page))
        offered = nil
    }

    func pushOffered(_ id: String) -> Bool {
        guard let page = offered, page.article.stackIdentifier == id, current?.article.stackWebPageId != page.article.stackWebPageId else { return false }
        offered = nil
        push(page)
        return true
    }

    func push(_ page: Page) {
        prepare(page)
        readiness.set((page.controller.stackReady |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.readiness.set(nil)
            self?.perform { [weak self] in self?.commitPush(page) }
        }))
    }

    func back() {
        perform { [weak self] in self?.commitPop() }
    }

    func rendered() {
        if renderContinuation != nil, isRenderIdle() {
            fireRender()
        }
        flushInitialAppearance()
    }

    private func perform(_ operation: @escaping () -> Void) {
        if isTransitioning {
            queued = operation
        } else {
            operation()
        }
    }

    private func prepare(_ page: Page) {
        page.controller.stackPrepare(size: pageSizeProvider?() ?? pageSize)
    }

    private func flushInitialAppearance() {
        guard awaitsInitialAppearance, hostDidAppear, let page = current, page.controller.stackIsInWindow else { return }
        awaitsInitialAppearance = false
        page.controller.stackDidAppear(initialAppearanceAnimated)
    }

    private func makeKey() -> String {
        nextKey += 1
        return "p\(nextKey)"
    }

    private func settledMount() -> [(page: Page, side: Side)] {
        guard let top = stack.last else { return [] }
        return [(top, .front)]
    }

    private func publishPages() {
        pages.set(.list(mounted.map { entry in
            .record(["key": .string(entry.page.key), "side": .int(entry.side.rawValue)])
        }))
    }

    private func commitPush(_ page: Page) {
        guard let previous = stack.last, previous !== page else { return }
        if let index = stack.firstIndex(where: { $0 === page }) {
            stack.remove(at: index)
        }
        page.key = makeKey()
        stack.append(page)
        observeActivePage()
        guard appeared else {
            mounted = settledMount()
            publishPages()
            return
        }
        isTransitioning = true
        awaitsInitialAppearance = false
        previous.controller.stackWillDisappear(true)
        page.controller.stackWillAppear(true)
        mounted = [(previous, .front), (page, .right)]
        publishPages()
        afterRender { [weak self] in
            guard let self else { return }
            self.mounted = [(previous, .behind), (page, .front)]
            self.publishPages()
            self.settle(after: self.slideDuration) { [weak self] in
                self?.mounted = self?.settledMount() ?? []
                self?.publishPages()
                previous.controller.stackDidDisappear(true)
                page.controller.stackDidAppear(true)
                page.controller.stackBecomeFirstResponder()
                self?.finishTransition()
            }
        }
    }

    private func commitPop() {
        guard stack.count > 1 else { return }
        let removed = stack.removeLast()
        removed.controller.stackRemoved()
        guard let revealed = stack.last else { return }
        observeActivePage()
        guard appeared else {
            mounted = settledMount()
            publishPages()
            return
        }
        isTransitioning = true
        awaitsInitialAppearance = false
        removed.controller.stackWillDisappear(true)
        revealed.controller.stackWillAppear(true)
        prepare(revealed)
        mounted = [(revealed, .behind), (removed, .front)]
        publishPages()
        afterRender { [weak self] in
            guard let self else { return }
            self.mounted = [(revealed, .front), (removed, .right)]
            self.publishPages()
            self.settle(after: self.slideDuration) { [weak self] in
                self?.mounted = self?.settledMount() ?? []
                self?.publishPages()
                removed.controller.stackDidDisappear(true)
                revealed.controller.stackDidAppear(true)
                revealed.controller.stackBecomeFirstResponder()
                self?.finishTransition()
            }
        }
    }

    private func finishTransition() {
        isTransitioning = false
        if let operation = queued {
            queued = nil
            operation()
        }
    }

    private func settle(after delay: TimeInterval, _ work: @escaping () -> Void) {
        settleItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.settleItem = nil
            work()
        }
        settleItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func afterRender(_ work: @escaping () -> Void) {
        renderContinuation = work
        renderFallbackItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.fireRender()
        }
        renderFallbackItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + renderFallback, execute: item)
    }

    private func fireRender() {
        renderFallbackItem?.cancel()
        renderFallbackItem = nil
        guard let work = renderContinuation else { return }
        renderContinuation = nil
        work()
    }

    private func observeActivePage() {
        guard let page = current?.article else { return }
        if observedArticle !== page {
            find.close()
        }
        observedArticle?.stackObserveScroll(nil)
        observedArticle = page
        let title = page.stackWindowTitle
        window?.title = title
        window?.setAccessibilityTitle(title)
        onCurrentChanged?(page)
        update([
            "id": .string(page.stackIdentifier),
            "websiteName": page.websiteName.map(Value.string) ?? .null,
            "stackDepth": .int(stack.count),
            "scrolled": .bool(page.stackIsScrolled),
            "progress": .int(0)
        ])
        page.stackObserveScroll { [weak self] scrolled in
            self?.update(["scrolled": .bool(scrolled)])
        }
        progress.set((page.stackProgress |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.update(["progress": .double(Double(value))])
        }))
    }
}

final class InstantPageStackPageControl: LoomNativeControl {
    private let container: InstantPageHostedView

    var view: NSView { container }

    var followsAncestorMotion: Bool { true }

    init(controller: InstantPageStackController) {
        self.container = InstantPageHostedView(controller: controller)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        container.layer?.backgroundColor = theme.colors["background"]
    }
}

final class InstantPageHostedView: NSView {
    private let controller: InstantPageStackController

    init(controller: InstantPageStackController) {
        self.controller = controller
        let hosted = controller.stackHostedView
        super.init(frame: hosted.frame)
        wantsLayer = true
        hosted.frame = bounds
        addSubview(hosted)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool {
        true
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        for subview in subviews {
            subview.frame = bounds
        }
    }

    override func accessibilityChildren() -> [Any]? {
        NSAccessibility.unignoredChildren(from: subviews)
    }
}
