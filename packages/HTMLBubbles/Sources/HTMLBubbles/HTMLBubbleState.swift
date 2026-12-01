import Cocoa
import TGUIKit
import WidgetSandbox
import SwiftSignalKit
import WidgetRenderXPC
import Localization
import LockdownMode

public protocol HTMLBubbleVisibility: AnyObject {
    var isHTMLBubbleVisible: Bool { get }
}

struct HTMLBubbleSummary {
    let plainText: String
    let isWidget: Bool

    init(_ html: String) {
        plainText = HTMLBubbleState.plainText(from: html)
        isWidget = HTMLBubbleState.isWidget(html)
    }
}

public enum HTMLWidgetAction {
    case openLink(URL)
    case openTelegramLink(URL)
}

public final class HTMLBubbleState: NSObject {
    public var source: String {
        lock.lock()
        defer { lock.unlock() }
        return currentSource
    }
    private var currentSource: String
    private var lockdownObserver: NSObjectProtocol?
    public let outgoing: Bool
    public var isWidget: Bool { lock.lock(); defer { lock.unlock() }; return summary.isWidget }
    public var plainText: String { lock.lock(); defer { lock.unlock() }; return summary.plainText }
    private var summary: HTMLBubbleSummary
    public let conversationId: String?
    public let engine: HTMLRenderEngine
    public let selfContained: Bool
    let renderStats = HTMLRenderStats()

    public var linkHandler: ((HTMLBubbleState, String) -> Void)?
    public var widgetRequestHandler: ((WidgetRequest, @escaping (Result<WidgetRequestAnswer, WidgetRequestFailure>) -> Void) -> Void)?
    public var widgetWalletHandler: ((WalletCall, @escaping (Result<WidgetRequestAnswer, WidgetRequestFailure>) -> Void) -> Void)?
    public var widgetCopyHandler: ((String) -> Void)?
    var widgetWatchHandler: (() -> Void)?
    var widgetVisible = false
    var widgetPreview = false
    var widgetPreviewLocale = "en-US"
    private var currentWidgetData = WidgetData()
    private var currentContentSafeArea = WidgetContentSafeArea()

    var widgetContentSafeArea: WidgetContentSafeArea {
        lock.lock()
        defer { lock.unlock() }
        return currentContentSafeArea
    }

    public func setWidgetContentSafeArea(timestampSize: CGSize, overlays: Bool, rightToLeft: Bool) {
        let area = Self.widgetContentSafeArea(timestampSize: timestampSize, overlays: overlays, rightToLeft: rightToLeft)
        lock.lock()
        guard area != currentContentSafeArea else {
            lock.unlock()
            return
        }
        currentContentSafeArea = area
        twidgetLayouts.removeAll()
        let prepared = twidgetPrepared?.value.host
        lock.unlock()
        let update = { [weak self] in
            guard let self else { return }
            let current = self.widgetContentSafeArea
            prepared?.setContentSafeArea(current)
            self.twidgetBubble?.setContentSafeArea(current)
        }
        if Thread.isMainThread { update() } else { DispatchQueue.main.async(execute: update) }
    }

    static func widgetContentSafeArea(timestampSize: CGSize, overlays: Bool, rightToLeft: Bool) -> WidgetContentSafeArea {
        guard overlays, timestampSize.width > 0, timestampSize.height > 0 else {
            return WidgetContentSafeArea()
        }
        let bottom = min(64, ceil(timestampSize.height + 8))
        let corner = min(200, ceil(timestampSize.width + 8))
        return WidgetContentSafeArea(bottom: Double(bottom), cornerLeft: rightToLeft ? Double(corner) : 0, cornerRight: rightToLeft ? 0 : Double(corner))
    }

    public internal(set) var isProfilePage = false
    private var currentSafeArea = WidgetSafeArea()
    private var currentViewportHeight: Double = 0

    var widgetSafeArea: WidgetSafeArea {
        lock.lock()
        defer { lock.unlock() }
        return currentSafeArea
    }

    var widgetViewportHeight: Double {
        lock.lock()
        defer { lock.unlock() }
        return currentViewportHeight
    }

    public func configureProfilePage(viewportHeight: CGFloat, safeArea: WidgetSafeArea, contentSafeArea: WidgetContentSafeArea) {
        let viewport = Double(max(viewportHeight, 0))
        lock.lock()
        guard isProfilePage else {
            lock.unlock()
            return
        }
        guard viewport != currentViewportHeight || safeArea != currentSafeArea || contentSafeArea != currentContentSafeArea else {
            lock.unlock()
            return
        }
        currentViewportHeight = viewport
        currentSafeArea = safeArea
        currentContentSafeArea = contentSafeArea
        twidgetLayouts.removeAll()
        let prepared = twidgetPrepared?.value.host
        lock.unlock()
        let update = { [weak self] in
            guard let self else { return }
            prepared?.setViewportHeight(viewport)
            prepared?.setSafeArea(safeArea)
            prepared?.setContentSafeArea(contentSafeArea)
            self.twidgetBubble?.setViewportHeight(viewport)
            self.twidgetBubble?.setSafeArea(safeArea)
            self.twidgetBubble?.setContentSafeArea(contentSafeArea)
        }
        if Thread.isMainThread { update() } else { DispatchQueue.main.async(execute: update) }
    }

    var widgetData: WidgetData {
        lock.lock()
        defer { lock.unlock() }
        return currentWidgetData
    }

    public func updateWidgetData(_ data: WidgetData) {
        lock.lock()
        currentWidgetData = data
        let prepared = twidgetPrepared?.value.host
        lock.unlock()
        let update = { [weak self] in
            prepared?.setData(data)
            self?.twidgetHost?.setData(data)
        }
        if Thread.isMainThread { update() } else { DispatchQueue.main.async(execute: update) }
    }

    public var widgetActionHandler: ((HTMLBubbleState, HTMLWidgetAction) -> Void)?
    public var heightHint: CGFloat = 0
    public internal(set) var fixedHeight: CGFloat?
    var requestedHeight: CGFloat?
    public var maximumWidgetHeight: CGFloat = HTMLWidgetPayload.maximumHeight {
        didSet {
            if let requestedHeight {
                heightHint = HTMLWidgetPayload.clampedHeight(requestedHeight, maximum: maximumWidgetHeight)
                fixedHeight = heightHint
            }
        }
    }
    public internal(set) var isWidgetMessage = false
    private var attachedWidgetContext: HTMLWidgetContext?
    private var widgetStorageGeneration = 0
    private var liveHostDied = false
    private weak var deadHost: WidgetHost?
    private var engineRestarts: [CFTimeInterval] = []
    private weak var restartingHost: WidgetHost?
    static var stoppedLabel: String {
        return strings().htmlBubbleStateWidgetStopped
    }
    private var bubbleStorageGeneration = 0
    public var showsStats: Bool = true
    public weak var visibility: HTMLBubbleVisibility?

    private let lock = NSLock()
    private var keys: [String]
    private var body: String
    private var version: Int = 0
    private var transitionVersion: Int = -1
    private var transitionKind: String?
    var mayHavePins: Bool { lock.lock(); defer { lock.unlock() }; return sourceMayHavePins }
    private var sourceMayHavePins: Bool
    private var payloadGeneration = 0
    private var loadingPayload = false
    private var payloadReady: Bool { lock.lock(); defer { lock.unlock() }; return !loadingPayload }
    private var twidgetBubble: WidgetBubble?
    private var twidgetRenderer: TwidgetRendering? {
        didSet { wireTwidgetSelection() }
    }

    public var twidgetSelectedText: String? {
        return twidgetRenderer?.selectedText
    }

    public var twidgetSelectionChanged: ((Bool) -> Void)? {
        didSet { wireTwidgetSelection() }
    }

    public var twidgetSelectionColor: NSColor? {
        didSet { wireTwidgetSelection() }
    }

    public func clearTwidgetSelection() {
        twidgetRenderer?.clearTextSelection()
    }

    private func wireTwidgetSelection() {
        guard let renderer = twidgetRenderer else {
            return
        }
        let apply = { [weak self, weak renderer] in
            guard let self = self, let renderer = renderer else {
                return
            }
            renderer.onTextSelectionChange = { [weak self] selected in
                self?.twidgetSelectionChanged?(selected)
            }
            if let color = self.twidgetSelectionColor {
                renderer.textSelectionColor = color
            }
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }
    private var twidgetRendererExecutor: WidgetExecutor?
    private struct TwidgetLayout {
        let height: CGFloat
        let resizeAnchor: WidgetResizeAnchor
    }
    private var twidgetLayout = TwidgetLayout(height: 0, resizeAnchor: .top)
    private var twidgetLayouts: [String: TwidgetLayout] = [:]
    private var twidgetPrepared: (key: String, value: WidgetPrepared)?
    private var remotePrepared: (key: String, host: WidgetHost, renderer: TwidgetRendering)?
    private var twidgetLiveKey: String?
    private var twidgetHasHost = false
    private var twidgetMeasured: [() -> Void] = []
    var twidgetHostChanged: (() -> Void)?
    weak var twidgetHostChangedOwner: AnyObject?
    private let twidgetTimeout = MetaDisposable()

    private var observers: [Int: () -> Void] = [:]
    private var nextObserver = 0

    private static let widgetWarmup: Void = {
        _ = HTMLBubbleState.sandboxLibraries
        _ = TwidgetRemoteRendering.breakerInstalled
        WidgetWarmup.prewarm(renderers: 0, engines: 1, validators: 1)
    }()

    static func prewarmLibraries() {
        _ = HTMLBubbleState.sandboxLibraries
    }

    public convenience init(html: String, outgoing: Bool, activeKeys: [String] = [], conversationId: String? = nil, engine: HTMLRenderEngine = .twidget, selfContained: Bool = false) {
        self.init(html: html, outgoing: outgoing, activeKeys: activeKeys, conversationId: conversationId, engine: engine, selfContained: selfContained, summary: nil)
    }

    init(html: String, outgoing: Bool, activeKeys: [String], conversationId: String?, engine: HTMLRenderEngine, selfContained: Bool, summary: HTMLBubbleSummary?) {
        _ = HTMLBubbleState.sandboxLibraries
        self.currentSource = html
        self.engine = engine
        self.selfContained = selfContained
        self.outgoing = outgoing
        let summary = summary ?? HTMLBubbleSummary(html)
        self.summary = summary
        self.keys = activeKeys
        self.body = html
        self.conversationId = conversationId
        self.sourceMayHavePins = HTMLBubbleState.containsASCII(html, "data-pin")
        super.init()
        lockdownObserver = NotificationCenter.default.addObserver(forName: LockdownMode.changed, object: nil, queue: .main) { [weak self] _ in
            self?.lockdownPolicyChanged()
        }
    }

    private func lockdownPolicyChanged() {
        guard isWidgetMessage || isWidget || widgetPreview else { return }
        if LockdownMode.effectiveRule(for: .miniApps, scope: .extended) == .never {
            lock.lock()
            let prepared = twidgetPrepared?.value
            twidgetPrepared = nil
            twidgetLayouts.removeAll()
            version += 1
            lock.unlock()
            prepared?.discard()
            dropRemotePrepared()
            twidgetBubble?.slot.drop?()
            twidgetBubble?.clearSnapshot()
            twidgetBubble?.slot.markLive(false)
        }
        twidgetBubble?.slot.setNeedsUpdate()
        notify()
    }

    func loadWidgetPayload(_ payload: Data) {
        lock.lock()
        payloadGeneration += 1
        let generation = payloadGeneration
        loadingPayload = true
        lock.unlock()
        HTMLWidgetPayload.decode(payload) { [weak self] html in
            let html = html ?? "<p>\(strings().htmlWidgetStoreWidgetUnavailable)</p>"
            let summary = HTMLBubbleSummary(html)
            let pins = Self.containsASCII(html, "data-pin")
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.lock.lock()
                guard self.payloadGeneration == generation else { self.lock.unlock(); return }
                self.loadingPayload = false
                self.currentSource = html
                self.body = html
                self.summary = summary
                self.sourceMayHavePins = pins
                self.version += 1
                self.twidgetLayouts.removeAll()
                let prepared = self.twidgetPrepared
                self.twidgetPrepared = nil
                self.lock.unlock()
                prepared?.value.discard()
                self.dropRemotePrepared()
                if let bubble = self.twidgetBubble {
                    bubble.slot.drop?()
                    bubble.clearSnapshot()
                    bubble.morph(html: html) { [weak self, weak bubble] applied in
                        guard applied else { return }
                        bubble?.slot.markLive(false)
                        bubble?.slot.setNeedsUpdate()
                        self?.notify()
                    }
                } else {
                    self.notify()
                }
            }
        }
    }

    deinit {
        if let lockdownObserver {
            NotificationCenter.default.removeObserver(lockdownObserver)
        }
        if let widgetWatchHandler {
            DispatchQueue.main.async(execute: widgetWatchHandler)
        }
        twidgetTimeout.dispose()
        if let context = attachedWidgetContext {
            HTMLWidgetStorage.shared.flush(context)
        }
        let bubble = twidgetBubble
        let prepared = twidgetPrepared?.value
        let remote = remotePrepared?.host
        if bubble != nil || prepared != nil || remote != nil {
            let release = {
                prepared?.discard()
                remote?.destroy()
                _ = bubble
            }
            if Thread.isMainThread {
                release()
            } else {
                DispatchQueue.main.async(execute: release)
            }
        }
    }

    public func attachWidget(_ context: HTMLWidgetContext) {
        lock.lock()
        if attachedWidgetContext == nil {
            attachedWidgetContext = context
        }
        lock.unlock()
    }

    var widgetContext: HTMLWidgetContext? {
        lock.lock()
        defer { lock.unlock() }
        return attachedWidgetContext
    }

    public var statsReservedHeight: CGFloat {
        return HTMLBubbleStatsOverlay.reservedHeight(self)
    }

    public var contentVersion: Int {
        lock.lock()
        defer { lock.unlock() }
        return version
    }

    public var activeKeys: [String] {
        lock.lock()
        defer { lock.unlock() }
        return keys
    }

    public func layout(width: CGFloat, appearance: HTMLBubbleAppearance) -> NSSize {
        return twidgetSize(width: width)
    }

    func twidgetSize(width: CGFloat) -> NSSize {
        lock.lock()
        defer { lock.unlock() }
        let measured = cachedTwidgetLayout(width: width)?.height
        let fallback = twidgetLayout.height > 0 ? twidgetLayout.height : max(heightHint, engine == .webKit ? 320 : 0)
        if isProfilePage {
            return NSSize(width: width, height: CGFloat(WidgetSurface.profile.height(content: Double(measured ?? fallback), viewport: currentViewportHeight)))
        }
        if isWidgetMessage {
            return NSSize(width: width, height: fixedHeight ?? HTMLWidgetPayload.clampedHeight(measured ?? fallback, maximum: maximumWidgetHeight))
        }
        return NSSize(width: width, height: max(measured ?? fallback, 60))
    }

    private func cachedTwidgetLayout(width: CGFloat) -> TwidgetLayout? {
        let prefix = "\(Int(width))|"
        if let key = twidgetLiveKey, key.hasPrefix(prefix), let layout = twidgetLayouts[key] {
            return layout
        }
        return twidgetLayouts.first { $0.key.hasPrefix(prefix) }?.value
    }

    func needsTwidgetPrepare(width: CGFloat) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !twidgetHasHost && twidgetPrepared == nil && !twidgetLayouts.keys.contains { $0.hasPrefix("\(Int(width))|") }
    }

    func knowsTwidgetHeight(width: CGFloat) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return twidgetLayouts.keys.contains { $0.hasPrefix("\(Int(width))|") }
    }

    private static func twidgetKey(width: CGFloat, theme: String) -> String {
        return "\(Int(width))|\(theme)"
    }

    private static let twidgetShells: Void = {
        guard let inProcess = TwidgetRemoteRendering.inProcess else {
            return
        }
        WidgetShellPool.shared.factory = { width in
            let renderer = inProcess("light", width)
            (renderer as? TwidgetRendering)?.preparesOffscreen = true
            return renderer
        }
    }()

    private func twidgetHTML(appearance: HTMLBubbleAppearance) -> String {
        if selfContained {
            return source
        }
        lock.lock()
        defer { lock.unlock() }
        return "<style>\(appearance.css)</style>" + wrap(currentSource, appearance: appearance)
    }

    private static let sandboxFeatures: Set<String> = ["binaryOps", "canvasWords", "webAnimations", "morphUpdates"]

    private static let sandboxLibraries: Void = {
        if Thread.isMainThread {
            EnginePool.shared.features = sandboxFeatures
        } else {
            DispatchQueue.main.async {
                EnginePool.shared.features = sandboxFeatures
            }
        }
    }()

    private func twidgetOptions() -> WidgetHost.Options {
        _ = HTMLBubbleState.sandboxLibraries
        var options = WidgetHost.Options()
        if let context = widgetContext {
            options.locale = context.locale
            options.context = context.runtime
            options.storage = HTMLWidgetStorage.shared.storage(for: context)
        }
        options.context.preview = widgetPreview
        if widgetPreview {
            options.locale = widgetPreviewLocale
        }
        options.data = widgetData
        options.contentSafeArea = widgetContentSafeArea
        options.safeArea = widgetSafeArea
        options.viewportHeight = widgetViewportHeight
        options.maximumHeight = isWidgetMessage ? fixedHeight ?? maximumWidgetHeight : 16_384
        options.asyncValidation = true
        options.sharedValidatorThread = true
        options.startBeforeRendererReady = true
        options.pools = true
        options.features = HTMLBubbleState.sandboxFeatures
        options.policy = .strict
        options.nativeScrolling = engine == .twidget
        options.meterKey = widgetCrashKey ?? "document|\(source.hashValue)"
        if !isWidgetMessage {
            options.assetResolver = TwidgetRemoteRendering.iconResolver
        }
        return options
    }

    public static let backgroundPrepare = UserDefaults.standard.object(forKey: "HTMLBubbles.backgroundPrepare") as? Bool ?? true

    private func onTwidgetRenderer(_ body: @escaping (TwidgetRendering) -> Void) {
        guard let renderer = twidgetRenderer else {
            return
        }
        guard let executor = twidgetRendererExecutor ?? twidgetBubble?.host?.executor, !executor.isCurrent else {
            body(renderer)
            return
        }
        executor.async {
            body(renderer)
        }
    }

    public enum AgentFailure: Error {
        case notRunning
        case notFound
        case unsupportedKey
    }

    public var isAgentReachable: Bool {
        return twidgetRenderer != nil && twidgetHost != nil
    }

    public func agentState(completion: @escaping (Result<[String: Any], AgentFailure>) -> Void) {
        guard twidgetRenderer != nil else {
            completion(.failure(.notRunning))
            return
        }
        onTwidgetRenderer { renderer in
            if let remote = renderer as? RemoteWidgetRenderer {
                remote.agentState { state in
                    completion(state.map { .success($0) } ?? .failure(.notRunning))
                }
                return
            }
            DispatchQueue.main.async { completion(.failure(.notRunning)) }
        }
    }

    public func agentEvaluate(_ code: String, completion: @escaping (Result<String, AgentFailure>) -> Void) {
        guard let host = twidgetHost else {
            completion(.failure(.notRunning))
            return
        }
        host.evaluateInWidget(code) { value in
            completion(value.map { .success($0) } ?? .failure(.notRunning))
        }
    }

    public func agentClick(element: Int?, point: CGPoint?, completion: @escaping (Result<CGPoint, AgentFailure>) -> Void) {
        guard twidgetRenderer != nil else {
            completion(.failure(.notRunning))
            return
        }
        onTwidgetRenderer { renderer in
            if let remote = renderer as? RemoteWidgetRenderer {
                remote.agentClick(element: element, point: point) { clicked in
                    completion(clicked.map { .success($0) } ?? .failure(element == nil ? .notRunning : .notFound))
                }
                return
            }
            DispatchQueue.main.async { completion(.failure(.notRunning)) }
        }
    }

    public func agentPress(keys: [String], completion: @escaping (Result<Int, AgentFailure>) -> Void) {
        let named: Set<String> = ["ArrowLeft", "ArrowRight", "ArrowDown", "ArrowUp", "Enter", "Space", "Escape", "Backspace", "Tab", "Delete"]
        let events = keys.filter { named.contains($0) || $0.count == 1 }
        guard events.count == keys.count else {
            completion(.failure(.unsupportedKey))
            return
        }
        guard twidgetRenderer != nil else {
            completion(.failure(.notRunning))
            return
        }
        onTwidgetRenderer { renderer in
            if let remote = renderer as? RemoteWidgetRenderer {
                remote.agentPress(keys: keys) { sent in
                    completion(sent == events.count ? .success(sent) : .failure(.notRunning))
                }
                return
            }
            DispatchQueue.main.async { completion(.failure(.notRunning)) }
        }
    }

    /// Boots the widget off the main thread (any thread but main), runs its load-time script and lays it out,
    /// waiting up to `wait` for the exact height. The bubble adopts the prepared host when it goes live.
    @discardableResult
    public func prepareTwidget(appearance: HTMLBubbleAppearance, width: CGFloat, wait: TimeInterval) -> Bool {
        guard payloadReady, !widgetStopped else { return false }
        if usesRemoteRenderer, engine == .twidget, width > 0 {
            TwidgetRemotePrepare.enqueue(self, appearance: appearance, width: width)
            return false
        }
        guard HTMLBubbleState.backgroundPrepare, engine == .twidget, width > 0, !usesRemoteRenderer else {
            return false
        }
        if Thread.isMainThread {
            if needsTwidgetPrepare(width: width) {
                TwidgetDeferredPrepare.enqueue(self, appearance: appearance, width: width)
            }
            return false
        }
        let theme = appearance.dark ? "dark" : "light"
        let key = HTMLBubbleState.twidgetKey(width: width, theme: theme)
        lock.lock()
        let known = twidgetLayouts[key] != nil
        let running = twidgetPrepared?.key == key ? twidgetPrepared?.value : nil
        let live = twidgetHasHost
        lock.unlock()
        if known || live {
            return true
        }
        let budget = TwidgetPrepareBudget.take(wait)
        let started = CACurrentMediaTime()
        let prepared: WidgetPrepared
        if let running = running {
            prepared = running
        } else if budget <= 0 {
            TwidgetDeferredPrepare.enqueue(self, appearance: appearance, width: width)
            return false
        } else if let made = startTwidgetPrepare(appearance: appearance, width: width) {
            prepared = made
        } else {
            TwidgetPrepareBudget.spent(CACurrentMediaTime() - started)
            TwidgetDeferredPrepare.enqueue(self, appearance: appearance, width: width)
            return false
        }
        let ready = prepared.wait(timeout: max(0, budget - (CACurrentMediaTime() - started)))
        TwidgetPrepareBudget.spent(CACurrentMediaTime() - started)
        if ready {
            recordPrepared(prepared, key: key)
        }
        return ready
    }

    @discardableResult
    func startTwidgetPrepare(appearance: HTMLBubbleAppearance, width: CGFloat) -> WidgetPrepared? {
        guard payloadReady, engine == .twidget, !widgetStopped, !usesRemoteRenderer else { return nil }
        let theme = appearance.dark ? "dark" : "light"
        let key = HTMLBubbleState.twidgetKey(width: width, theme: theme)
        lock.lock()
        let known = twidgetLayouts[key] != nil
        let running = twidgetPrepared?.key == key ? twidgetPrepared?.value : nil
        let live = twidgetHasHost
        lock.unlock()
        if known || live {
            return nil
        }
        if let running = running {
            return running
        }
        _ = HTMLBubbleState.twidgetShells
        guard let made = WidgetPreparer.prepare(html: twidgetHTML(appearance: appearance), theme: appearance.widgetTheme, width: width, options: twidgetOptions()) else {
            WidgetShellPool.shared.prewarm(width: width)
            return nil
        }
        observeStorageCommits(made.host)
        made.onReady = { [weak self] prepared in
            self?.twidgetPrepareReady(prepared, key: key)
        }
        lock.lock()
        let previous = twidgetPrepared
        twidgetPrepared = (key, made)
        lock.unlock()
        if let previous = previous, previous.value !== made {
            previous.value.discard()
        }
        return made
    }

    private func recordPrepared(_ prepared: WidgetPrepared, key: String) {
        let height = prepared.height
        guard height > 0 else {
            return
        }
        lock.lock()
        let layout = TwidgetLayout(height: height, resizeAnchor: prepared.host.diagnostics.resizeAnchor)
        twidgetLayouts[key] = layout
        if twidgetLayout.height == 0 {
            twidgetLayout = layout
        }
        lock.unlock()
    }

    private func twidgetPrepareReady(_ prepared: WidgetPrepared, key: String) {
        lock.lock()
        let had = twidgetLayouts[key]
        lock.unlock()
        recordPrepared(prepared, key: key)
        if had == nil, prepared.height > 0 {
            notify()
        }
    }

    func prepareRemoteTwidget(appearance: HTMLBubbleAppearance, width: CGFloat) -> Bool {
        assert(Thread.isMainThread)
        guard payloadReady, usesRemoteRenderer, engine == .twidget, !widgetStopped, width > 0 else {
            return false
        }
        TwidgetRemoteRendering.prewarm(width: width)
        let theme = appearance.dark ? "dark" : "light"
        let key = HTMLBubbleState.twidgetKey(width: width, theme: theme)
        lock.lock()
        let live = twidgetHasHost
        lock.unlock()
        if live || remotePrepared?.key == key {
            return false
        }
        guard TwidgetRemoteRendering.canMake else {
            return false
        }
        var made: TwidgetRendering?
        var options = twidgetOptions()
        options.visible = false
        guard let host = try? WidgetHost(html: twidgetHTML(appearance: appearance), theme: appearance.widgetTheme, width: width, options: options, rendererFactory: { _, theme, width in
            let renderer: Renderer = TwidgetRemoteRendering.make(theme: theme, width: width) ?? TwidgetUnavailableRenderer(width: width)
            made = renderer as? TwidgetRendering
            return renderer
        }), let renderer = made else {
            return false
        }
        observeStorageCommits(host)
        host.onChange = { [weak self, weak host] diagnostics in
            guard let self = self, let host = host, diagnostics.height > 0, self.remotePrepared?.host === host else {
                return
            }
            self.recordRemoteLayout(key: key, height: diagnostics.height, resizeAnchor: diagnostics.resizeAnchor)
        }
        let previous = remotePrepared
        remotePrepared = (key, host, renderer)
        watchRenderService(renderer)
        previous?.host.destroy()
        return true
    }

    func dropRemotePrepared() {
        assert(Thread.isMainThread)
        let prepared = remotePrepared
        remotePrepared = nil
        prepared?.host.destroy()
    }

    private func recordRemoteLayout(key: String, height: CGFloat, resizeAnchor: WidgetResizeAnchor) {
        lock.lock()
        let had = twidgetLayouts[key]
        let layout = TwidgetLayout(height: height, resizeAnchor: resizeAnchor)
        twidgetLayouts[key] = layout
        if twidgetLayout.height == 0 {
            twidgetLayout = layout
        }
        lock.unlock()
        if had == nil || had?.height != height {
            notify()
        }
    }

    private func takeRemotePrepared(width: CGFloat, theme: String) -> (host: WidgetHost, renderer: TwidgetRendering)? {
        let key = HTMLBubbleState.twidgetKey(width: width, theme: theme)
        let prepared = remotePrepared
        remotePrepared = nil
        TwidgetRemotePrepare.forget(self)
        guard let prepared = prepared else {
            return nil
        }
        guard prepared.key == key else {
            prepared.host.destroy()
            return nil
        }
        prepared.host.onChange = nil
        return (prepared.host, prepared.renderer)
    }

    private func takePreparedHost(width: CGFloat, theme: String) -> WidgetHost? {
        let key = HTMLBubbleState.twidgetKey(width: width, theme: theme)
        lock.lock()
        let prepared = twidgetPrepared
        twidgetPrepared = nil
        lock.unlock()
        guard let prepared = prepared else {
            return nil
        }
        guard prepared.key == key, let host = prepared.value.adopt() else {
            prepared.value.discard()
            return nil
        }
        WidgetPreparer.adopted(prepared.value)
        return host
    }

    var twidgetHost: WidgetHost? {
        return twidgetBubble?.host
    }

    #if DEBUG
    public func debugTwidgetFrameState(completion: @escaping (String) -> Void) {
        guard twidgetRenderer != nil else {
            completion("no renderer")
            return
        }
        onTwidgetRenderer { renderer in
            if let remote = renderer as? RemoteWidgetRenderer {
                remote.ask(WidgetRemoteAsk(call: .stats)) { answer in
                    completion(answer.json ?? "no stats")
                }
                return
            }
            DispatchQueue.main.async { completion("no remote renderer") }
        }
    }

    public func debugTwidgetClick(attributes: [String: String], completion: @escaping (Bool) -> Void) {
        guard twidgetRenderer != nil else {
            completion(false)
            return
        }
        onTwidgetRenderer { renderer in
            if let remote = renderer as? RemoteWidgetRenderer {
                remote.debugClick(attributes: attributes, completion: completion)
                return
            }
            DispatchQueue.main.async { completion(false) }
        }
    }

    static func debugPointerClickMessage(_ message: String) -> String {
        guard var object = try? JSONSerialization.jsonObject(with: Data(message.utf8)) as? [String: Any], object["type"] as? String == "event", object["trusted"] as? Bool == true, var event = object["ev"] as? [String: Any], event["type"] as? String == "click" else {
            return message
        }
        event["detail"] = 1
        object["ev"] = event
        guard let data = try? JSONSerialization.data(withJSONObject: object) else {
            return message
        }
        return String(decoding: data, as: UTF8.self)
    }

    public var debugTwidgetSummary: String {
        guard let diagnostics = twidgetBubble?.host?.diagnostics else {
            return twidgetBubble == nil ? "nobubble" : "nohost"
        }
        let errors = diagnostics.logs.filter { $0.level == "error" }.map { $0.text }
        return "loaded=\(diagnostics.loaded) rendered=\(diagnostics.rendered) dead=\(diagnostics.dead ?? "-") lastError=\(diagnostics.lastError ?? "-") height=\(Int(diagnostics.height)) nodes=\(diagnostics.nodes) diags=\(diagnostics.diags.map { "\($0.key):\($0.value.count)" }.sorted().joined(separator: ",")) errors=\(errors.prefix(2).joined(separator: " | "))"
    }

    #endif

    func twidgetBubble(appearance: HTMLBubbleAppearance, width: CGFloat) -> WidgetBubble {
        assert(Thread.isMainThread)
        let theme = appearance.dark ? "dark" : "light"
        if let bubble = twidgetBubble {
            bubble.setTheme(appearance.widgetTheme)
            let matrix = presentation.contentFilter.flatMatrix
            onTwidgetRenderer { $0.colorMatrix = matrix }
            return bubble
        }
        let html: String
        if selfContained {
            html = source
        } else {
            lock.lock()
            html = "<style>\(appearance.css)</style>" + wrap(currentSource, appearance: appearance)
            lock.unlock()
        }
        _ = HTMLBubbleState.widgetWarmup
        _ = HTMLBubbleMenus.installed
        var options = twidgetOptions()
        if engine == .webKit {
            options.sharedWebKit = true
            options.recyclesRenderers = true
            RendererPool.shared.width = width
            RendererPool.shared.theme = theme
            RendererPool.shared.targetSize = 2
        }
        var made: ((TwidgetRendering) -> Void)?
        let remoteAllowed = usesRemoteRenderer
        let inProcess = TwidgetRemoteRendering.inProcess
        let factory: RendererFactory? = engine == .webKit ? nil : { [weak self] _, theme, width in
            if self?.serviceSuspended == true {
                let placeholder = TwidgetUnavailableRenderer(width: width)
                made?(placeholder)
                return placeholder
            }
            if remoteAllowed, let remote = TwidgetRemoteRendering.make(theme: theme, width: width) {
                if let rendering = remote as? TwidgetRendering {
                    made?(rendering)
                }
                return remote
            }
            if !remoteAllowed, let inProcess = inProcess {
                let renderer = inProcess(theme, width)
                if let rendering = renderer as? TwidgetRendering {
                    made?(rendering)
                }
                return renderer
            }
            let placeholder = TwidgetUnavailableRenderer(width: width)
            made?(placeholder)
            self?.retryRemoteRenderer(placeholder)
            return placeholder
        }
        let bubble = WidgetBubble(html: html, theme: appearance.widgetTheme, width: width, options: options, feed: HTMLTwidgetTableSpace.feed(for: engine), rendererFactory: factory)
        made = { [weak self, weak bubble] renderer in
            self?.twidgetRenderer = renderer
            self?.twidgetRendererExecutor = nil
            self?.watchRenderService(renderer)
            renderer.preparesOffscreen = bubble?.isPrepared ?? false
            renderer.colorMatrix = presentation.contentFilter.flatMatrix
        }
        bubble.holdsHeightOnRebuild = true
        bubble.onPrepareChange = { [weak self] prepared in
            self?.onTwidgetRenderer { $0.preparesOffscreen = prepared }
        }
        bubble.preparedHost = { [weak self, weak bubble] in
            if let self = self, self.engine == .twidget, self.usesRemoteRenderer {
                guard let prepared = self.takeRemotePrepared(width: width, theme: theme) else {
                    return nil
                }
                self.twidgetRenderer = prepared.renderer
                self.twidgetRendererExecutor = nil
                self.watchRenderService(prepared.renderer)
                return prepared.host
            }
            guard let self = self, self.engine == .twidget, !self.usesRemoteRenderer, let host = self.takePreparedHost(width: width, theme: theme) ?? self.freshWidgetHost(bubble) else {
                return nil
            }
            if let renderer = host.rendererObject as? TwidgetRendering {
                self.twidgetRenderer = renderer
                self.twidgetRendererExecutor = host.executor
                let prepared = bubble?.isPrepared ?? false
                host.executor.async {
                    renderer.preparesOffscreen = prepared
                }
            }
            return host
        }
        let create = bubble.slot.create
        bubble.slot.create = { [weak self] in
            guard let self, !self.widgetStopped else { return false }
            guard self.engine != .twidget || !TwidgetRemoteRendering.inServiceBackoff else { return false }
            return create?() ?? false
        }
        bubble.configure = { [weak self, weak bubble] host in
            host.stoppedLabel = HTMLWidgetStops.needsScript(self?.source ?? "") ? HTMLBubbleState.stoppedLabel : ""
            if self?.followsWidgetResizeAnchor == true, let renderer = host.rendererObject as? TwidgetRendering {
                host.executor.async { [weak host, weak renderer] in
                    guard let host = host, let renderer = renderer else {
                        return
                    }
                    renderer.resizeAnchor = host.diagnostics.resizeAnchor
                    let onChange = host.onChangeOnExecutor
                    host.onChangeOnExecutor = { [weak renderer] diagnostics in
                        renderer?.resizeAnchor = diagnostics.resizeAnchor
                        onChange?(diagnostics)
                    }
                }
            }
            let onChange = host.onChange
            host.onChange = { [weak self, weak host, weak bubble] diagnostics in
                onChange?(diagnostics)
                if diagnostics.rendered, let bubble = bubble {
                    self?.twidgetChanged(height: bubble.height, resizeAnchor: bubble.resizeAnchor)
                }
                if diagnostics.dead != nil, let host = host {
                    self?.widgetDied(host)
                }
            }
            host.onAction = { [weak self] action in
                self?.twidgetAction(action)
            }
            host.onRequest = { [weak self] request, complete in
                guard let handler = self?.widgetRequestHandler else { complete(.failure(.notAllowed)); return }
                handler(request, complete)
            }
            host.onWallet = { [weak self] call, complete in
                guard let handler = self?.widgetWalletHandler else { complete(.failure(.notAllowed)); return }
                handler(call, complete)
            }
            host.onCopyText = { [weak self] text in self?.widgetCopyHandler?(text) }
            host.onWatchPublicData = { [weak self] _ in self?.widgetWatchHandler?() }
            host.setData(self?.widgetData ?? WidgetData())
            host.setContentSafeArea(self?.widgetContentSafeArea ?? WidgetContentSafeArea())
            self?.observeStorageCommits(host)
        }
        bubble.onHostChange = { [weak self, weak bubble] in
            guard let self = self else {
                return
            }
            let hasHost = bubble?.host != nil
            self.lock.lock()
            self.twidgetHasHost = hasHost
            self.lock.unlock()
            if let host = bubble?.host {
                self.twidgetRendererExecutor = host.executor
                self.liveHostDied = false
            } else {
                self.twidgetRenderer = nil
                self.twidgetRendererExecutor = nil
                self.flushWidgetStorage()
                if !self.liveHostDied, let key = self.widgetCrashKey {
                    HTMLWidgetStore.resetCrashes(key)
                }
            }
            self.widgetWatchHandler?()
            self.twidgetHostChanged?()
        }
        bubble.onPauseChange = { [weak self] paused in
            self?.onTwidgetRenderer { $0.keepsTilesWhileHidden = paused }
        }
        bubble.onVisibilityChange = { [weak self, weak bubble] visible in
            self?.widgetVisible = visible
            self?.widgetWatchHandler?()
            if !visible {
                self?.flushWidgetStorage()
            }
            let paused = bubble?.slot.isPausedOnScreen ?? false
            self?.onTwidgetRenderer { renderer in
                renderer.keepsTilesWhileHidden = paused
                renderer.setVisible(visible)
            }
        }
        bubble.onHeightChange = { [weak self, weak bubble] in
            guard let self = self, let bubble = bubble else {
                return
            }
            self.twidgetChanged(height: bubble.height, resizeAnchor: bubble.resizeAnchor)
        }
        bubble.onContent = { [weak self] in
            self?.flushTwidgetMeasured()
        }
        bubble.captureSnapshot = { [weak self] in
            return self?.twidgetRenderer?.captureSnapshot()
        }
        if engine == .webKit {
            bubble.captureSnapshotAsync = { [weak bubble] completion in
                guard let host = bubble?.host else { return completion(nil) }
                host.snapshot { image in
                    completion(image.flatMap { HTMLTwidgetSnapshot.capture($0) })
                }
            }
        }
        bubble.onSnapshotChange = { [weak self] in
            self?.twidgetHostChanged?()
        }
        bubble.onHostContent = { [weak self] in
            self?.twidgetHostChanged?()
        }
        lock.lock()
        twidgetLiveKey = HTMLBubbleState.twidgetKey(width: width, theme: theme)
        lock.unlock()
        bubbleStorageGeneration = widgetStorageGeneration
        twidgetBubble = bubble
        return bubble
    }

    private var widgetCrashKey: String? {
        guard isWidgetMessage, let context = widgetContext else {
            return nil
        }
        return "\(context.basePath)|\(context.messageId)|\(source.hashValue)"
    }

    var widgetStopped: Bool {
        if (isWidgetMessage || isWidget || widgetPreview), LockdownMode.effectiveRule(for: .miniApps, scope: .extended) == .never {
            return true
        }
        guard let key = widgetCrashKey else {
            return false
        }
        return HTMLWidgetStore.crashCount(key) >= HTMLWidgetStore.crashLimit
    }

    private var widgetLogName: String {
        return widgetContext.map { "widget \($0.messageId)" } ?? "html bubble"
    }

    private func watchRenderService(_ renderer: TwidgetRendering) {
        guard let remote = renderer as? RemoteWidgetRenderer else {
            return
        }
        remote.onDied = { [weak self, weak remote] reason in
            guard let self = self, let remote = remote else {
                return
            }
            self.renderServiceEnded(remote, reason: reason)
        }
    }

    private func retryRemoteRenderer(_ placeholder: TwidgetUnavailableRenderer) {
        HTMLWidgetStops.log("\(widgetLogName) shows the unavailable placeholder: the widget service is not available")
        DispatchQueue.main.asyncAfter(deadline: .now() + TwidgetRemoteRendering.retryDelay) { [weak self, weak placeholder] in
            guard let self = self, let placeholder = placeholder, !self.serviceSuspended, self.twidgetRenderer === placeholder, let bubble = self.twidgetBubble, let host = bubble.host, TwidgetRemoteRendering.canMake else {
                return
            }
            let now = CACurrentMediaTime()
            guard HTMLWidgetStops.allowsEngineRestart(after: self.engineRestarts, now: now) else {
                return
            }
            self.engineRestarts = self.engineRestarts.filter { now - $0 < HTMLWidgetStops.engineRestartWindow } + [now]
            guard bubble.host === host else {
                return
            }
            bubble.slot.drop?()
            bubble.slot.markLive(false)
            bubble.slot.setNeedsUpdate()
        }
    }

    private var serviceSuspended = false
    private var serviceBackoff: TimeInterval = 0
    static var serviceBackoffStart: TimeInterval = 10
    static let serviceBackoffLimit: TimeInterval = 300

    var isRenderServiceSuspended: Bool {
        return serviceSuspended
    }

    private func suspendRenderService(_ bubble: WidgetBubble, reason: String) {
        serviceSuspended = true
        serviceBackoff = serviceBackoff == 0 ? HTMLBubbleState.serviceBackoffStart : min(serviceBackoff * 2, HTMLBubbleState.serviceBackoffLimit)
        HTMLWidgetStops.log("\(widgetLogName) shows the unavailable placeholder: the widget service stopped it (\(reason)); retrying in \(Int(serviceBackoff)) s")
        let rebuild: (WidgetBubble) -> Void = { bubble in
            bubble.slot.drop?()
            bubble.slot.markLive(false)
            bubble.slot.setNeedsUpdate()
        }
        DispatchQueue.main.async { [weak bubble] in
            if let bubble = bubble {
                rebuild(bubble)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + serviceBackoff) { [weak self, weak bubble] in
            guard let self = self, let bubble = bubble, self.serviceSuspended, self.twidgetBubble === bubble else {
                return
            }
            self.serviceSuspended = false
            self.engineRestarts.removeAll()
            rebuild(bubble)
        }
    }

    private func renderServiceEnded(_ remote: RemoteWidgetRenderer, reason: String) {
        assert(Thread.isMainThread)
        if remotePrepared?.renderer === remote {
            dropRemotePrepared()
            return
        }
        guard twidgetRenderer === remote, let bubble = twidgetBubble, let host = bubble.host, restartingHost !== host else {
            return
        }
        restartingHost = host
        let now = CACurrentMediaTime()
        guard HTMLWidgetStops.allowsEngineRestart(after: engineRestarts, now: now) else {
            suspendRenderService(bubble, reason: reason)
            return
        }
        engineRestarts = engineRestarts.filter { now - $0 < HTMLWidgetStops.engineRestartWindow } + [now]
        HTMLWidgetStops.log("\(widgetLogName) restarts after the render service ended (\(reason); \(engineRestarts.count) in \(Int(HTMLWidgetStops.engineRestartWindow)) s)")
        DispatchQueue.main.async { [weak bubble, weak host] in
            guard let bubble = bubble, let host = host, bubble.host === host else {
                return
            }
            bubble.slot.drop?()
            bubble.slot.markLive(false)
            bubble.slot.setNeedsUpdate()
        }
    }

    private func widgetDied(_ host: WidgetHost) {
        assert(Thread.isMainThread)
        guard deadHost !== host, twidgetBubble?.host === host else {
            return
        }
        deadHost = host
        let diagnostics = host.diagnostics
        HTMLWidgetStops.log(HTMLWidgetStops.describe(diagnostics, widget: widgetLogName))
        let now = CACurrentMediaTime()
        if HTMLWidgetStops.isEngineLoss(diagnostics.dead), restartingHost === host {
            return
        }
        let outcome = HTMLWidgetStops.outcome(of: diagnostics.dead, restarts: engineRestarts, now: now)
        if outcome == .restart, let bubble = twidgetBubble {
            restartingHost = host
            engineRestarts = engineRestarts.filter { now - $0 < HTMLWidgetStops.engineRestartWindow } + [now]
            HTMLWidgetStops.log("\(widgetLogName) restarts after the engine service ended (\(engineRestarts.count) in \(Int(HTMLWidgetStops.engineRestartWindow)) s)")
            DispatchQueue.main.async { [weak bubble, weak host] in
                guard let bubble, let host, bubble.host === host else {
                    return
                }
                bubble.slot.drop?()
                bubble.slot.markLive(false)
                bubble.slot.setNeedsUpdate()
            }
            return
        }
        if outcome == .suspend, let bubble = twidgetBubble {
            restartingHost = host
            suspendRenderService(bubble, reason: diagnostics.dead ?? "")
            return
        }
        liveHostDied = true
        guard let key = widgetCrashKey else {
            return
        }
        let crashes = HTMLWidgetStore.recordCrash(key)
        guard crashes >= HTMLWidgetStore.crashLimit else {
            return
        }
        HTMLWidgetStops.log("\(widgetLogName) reached the crash limit (\(crashes) of \(HTMLWidgetStore.crashLimit)); it is not started again")
        twidgetBubble?.slot.create = { false }
    }

    private func observeStorageCommits(_ host: WidgetHost) {
        let observe: () -> Void = { [weak self, weak host] in
            guard let host = host else {
                return
            }
            host.onStorageCommit = { [weak self] area, values in
                self?.widgetStorageCommitted(area, values: values)
            }
        }
        if Thread.isMainThread {
            observe()
        } else {
            DispatchQueue.main.async(execute: observe)
        }
    }

    private func widgetStorageCommitted(_ area: WidgetStorageArea, values: [String: String]) {
        assert(Thread.isMainThread)
        guard let context = widgetContext else {
            return
        }
        HTMLWidgetStorage.shared.commit(area, values: values, context: context)
        widgetStorageGeneration += 1
    }

    private func flushWidgetStorage() {
        if let context = widgetContext {
            HTMLWidgetStorage.shared.flush(context)
        }
    }

    private func freshWidgetHost(_ bubble: WidgetBubble?) -> WidgetHost? {
        guard TwidgetRemoteRendering.inProcess != nil, isWidgetMessage, let bubble = bubble, bubbleStorageGeneration != widgetStorageGeneration else {
            return nil
        }
        _ = HTMLBubbleState.twidgetShells
        guard let prepared = WidgetPreparer.prepare(html: bubble.html, theme: bubble.theme, width: bubble.width, options: twidgetOptions(), tracked: false) else {
            return nil
        }
        observeStorageCommits(prepared.host)
        guard let host = prepared.adopt() else {
            return nil
        }
        bubbleStorageGeneration = widgetStorageGeneration
        return host
    }

    public func twidgetSlot(appearance: HTMLBubbleAppearance, width: CGFloat, locate: @escaping () -> CGRect?) -> WidgetFeedSlot? {
        guard engine.usesWidgetSandbox, width > 0 else {
            return nil
        }
        let slot = twidgetBubble(appearance: appearance, width: width).slot
        slot.locate = locate
        return slot
    }

    func twidgetAttachedRect(in document: NSView) -> CGRect? {
        guard let view = twidgetHostChangedOwner as? HTMLBubbleView, view.state === self, view.window != nil, view.window === document.window else {
            return nil
        }
        return view.convert(view.bounds, to: document)
    }

    func twidgetShown(outside scrollView: NSScrollView) -> Bool {
        guard let view = twidgetHostChangedOwner as? HTMLBubbleView, view.state === self else {
            return false
        }
        return view.isTwidgetShown(outside: scrollView)
    }

    var twidgetSnapshot: HTMLTwidgetSnapshot? {
        return twidgetBubble?.snapshot as? HTMLTwidgetSnapshot
    }

    func captureTwidgetSnapshot() -> HTMLTwidgetSnapshot? {
        return twidgetRenderer?.captureSnapshot()?.snapshot as? HTMLTwidgetSnapshot
    }

    public var canMorph: Bool {
        assert(Thread.isMainThread)
        return engine.usesWidgetSandbox && selfContained && twidgetBubble?.host != nil
    }

    public func morph(html: String, completion: @escaping (Bool) -> Void) {
        assert(Thread.isMainThread)
        guard canMorph, let bubble = twidgetBubble else {
            completion(false)
            return
        }
        bubble.morph(html: html) { [weak self] applied in
            guard let self = self, applied else {
                completion(false)
                return
            }
            self.lock.lock()
            self.currentSource = html
            self.body = html
            let prepared = self.twidgetPrepared
            self.twidgetPrepared = nil
            self.lock.unlock()
            prepared?.value.discard()
            completion(true)
        }
    }

    var twidgetReady: Bool {
        return twidgetBubble?.host != nil && twidgetBubble?.hostHasContent == true
    }

    func twidgetSnapshotShown() {
        twidgetBubble?.snapshotShown()
    }

    public func twidgetNeedsUpdate() {
        twidgetBubble?.slot.setNeedsUpdate()
    }

    func measureTwidget(appearance: HTMLBubbleAppearance, width: CGFloat, timeout: Double, completion: @escaping () -> Void) {
        assert(Thread.isMainThread)
        guard !widgetStopped, twidgetBubble(appearance: appearance, width: width).ensureHost() != nil else {
            completion()
            return
        }
        if twidgetBubble?.hasContent == true {
            completion()
            return
        }
        twidgetMeasured.append(completion)
        twidgetTimeout.set((Signal<Void, NoError>.single(Void()) |> delay(timeout, queue: Queue.mainQueue())).start(next: { [weak self] _ in
            self?.flushTwidgetMeasured()
        }))
    }

    private func twidgetAction(_ action: WidgetAction) {
        assert(Thread.isMainThread)
        guard let slot = twidgetBubble?.slot, slot.isLive, slot.isVisible, visibility?.isHTMLBubbleVisible ?? true else {
            return
        }
        let request: HTMLWidgetAction
        switch action {
        case let .openLink(url):
            request = .openLink(url)
        case let .openTelegramLink(url):
            request = .openTelegramLink(url)
        case .ready, .haptic:
            return
        }
        guard HTMLBubbleUserAction.allow(now: CACurrentMediaTime(), sinceInput: HTMLBubbleUserAction.inputAge()) else {
            return
        }
        if !isWidgetMessage, let linkHandler = linkHandler {
            switch request {
            case let .openLink(url), let .openTelegramLink(url):
                if let link = HTMLBubbleState.contentLink(url.absoluteString) {
                    linkHandler(self, link)
                }
            }
            return
        }
        widgetActionHandler?(self, request)
    }

    private func flushTwidgetMeasured() {
        let callbacks = twidgetMeasured
        twidgetMeasured.removeAll()
        twidgetTimeout.set(nil)
        callbacks.forEach { $0() }
    }

    var twidgetSandboxStats: SandboxStats? {
        return twidgetBubble?.host?.diagnostics.stats
    }

    public func twidgetResize(oldHeight: CGFloat, newHeight: CGFloat) -> HTMLTwidgetResize? {
        assert(Thread.isMainThread)
        guard let hint = twidgetRenderer?.resizeHint, abs(hint.oldHeight - oldHeight) <= 1, abs(hint.newHeight - newHeight) <= 1 else {
            return nil
        }
        return hint.resize
    }

    public func twidgetPrefersBottom(_ value: Bool) {
        assert(Thread.isMainThread)
        guard !followsWidgetResizeAnchor else {
            return
        }
        twidgetRenderer?.prefersBottomResize = value
    }

    private var usesRemoteRenderer: Bool {
        return engine == .twidget && TwidgetRemoteRendering.inProcess == nil
    }

    private var followsWidgetResizeAnchor: Bool {
        return isWidgetMessage && !HTMLWidgetTestMode.usesPreviousBehavior
    }

    public func twidgetMessageResizeAnchor(width: CGFloat, oldHeight: CGFloat, newHeight: CGFloat) -> TableRowResizeAnchor? {
        guard followsWidgetResizeAnchor else {
            return nil
        }
        lock.lock()
        let layout = cachedTwidgetLayout(width: width) ?? twidgetLayout
        lock.unlock()
        return layout.resizeAnchor == .bottom ? .bottom(oldHeight: oldHeight, newHeight: newHeight) : .top
    }

    public var resizePacing = TableRowResizePacing()

    var twidgetRendererStats: (frames: Int, update: Double, draw: Double, composited: Int)? {
        return twidgetRenderer?.stats
    }

    private func twidgetChanged(height: CGFloat, resizeAnchor: WidgetResizeAnchor) {
        lock.lock()
        let changed = height > 0 && abs(height - twidgetLayout.height) > 0.5
        if height > 0 {
            let layout = TwidgetLayout(height: height, resizeAnchor: resizeAnchor)
            twidgetLayout = layout
            if let key = twidgetLiveKey {
                twidgetLayouts[key] = layout
            }
        }
        lock.unlock()
        if changed {
            notifyHeightChange()
        }
    }

    private var heightNotifyPending = false
    static let heightNotifyInterval: TimeInterval = 1.0 / 60

    private func notifyHeightChange() {
        guard !heightNotifyPending else {
            return
        }
        heightNotifyPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + HTMLBubbleState.heightNotifyInterval) { [weak self] in
            guard let self = self else {
                return
            }
            self.heightNotifyPending = false
            if let meter = self.twidgetBubble?.host?.mainMeter {
                meter.measure { self.notify() }
            } else {
                self.notify()
            }
        }
    }

    public func renderKey(width: CGFloat, appearance: HTMLBubbleAppearance, scale: CGFloat) -> String {
        return renderKey(version: contentVersion, width: width, appearance: appearance, scale: scale)
    }

    public func renderKey(version: Int, width: CGFloat, appearance: HTMLBubbleAppearance, scale: CGFloat) -> String {
        return "\(version)|\(appearance.key)|\(Int(width))|\(scale)"
    }

    public func transition(after applied: Int, upTo rendered: Int) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let kind = transitionKind, transitionVersion > applied, transitionVersion <= rendered else {
            return nil
        }
        return kind
    }

    public func addObserver(_ observer: @escaping () -> Void) -> Int {
        assert(Thread.isMainThread)
        nextObserver += 1
        observers[nextObserver] = observer
        return nextObserver
    }

    public func removeObserver(_ token: Int) {
        assert(Thread.isMainThread)
        observers.removeValue(forKey: token)
    }

    private func notify() {
        for observer in observers.values {
            observer()
        }
    }

    static let contentLinkSchemes: Set<String> = ["https"]

    static func contentLink(_ url: String) -> String? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        guard let colon = trimmed.firstIndex(of: ":"), contentLinkSchemes.contains(trimmed[..<colon].lowercased()), !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            return nil
        }
        return trimmed
    }

    static func containsASCII(_ text: String, _ needle: String) -> Bool {
        let pattern = Array(needle.utf8)
        let scan: (UnsafeBufferPointer<UInt8>) -> Bool = { bytes in
            let count = bytes.count, length = pattern.count
            if length == 0 || count < length {
                return length == 0
            }
            var i = 0
            while i <= count - length {
                if bytes[i] == pattern[0] {
                    var j = 1
                    while j < length && bytes[i + j] == pattern[j] {
                        j += 1
                    }
                    if j == length {
                        return true
                    }
                }
                i += 1
            }
            return false
        }
        if let result = text.utf8.withContiguousStorageIfAvailable(scan) {
            return result
        }
        return Array(text.utf8).withUnsafeBufferPointer(scan)
    }

    static func containsBodyTag(_ text: String) -> Bool {
        let scan: (UnsafeBufferPointer<UInt8>) -> Bool = { bytes in
            let count = bytes.count
            if count < 5 {
                return false
            }
            var i = 0
            while i <= count - 5 {
                if bytes[i] == 0x3C, bytes[i + 1] | 0x20 == 0x62, bytes[i + 2] | 0x20 == 0x6F, bytes[i + 3] | 0x20 == 0x64, bytes[i + 4] | 0x20 == 0x79 {
                    return true
                }
                i += 1
            }
            return false
        }
        if let result = text.utf8.withContiguousStorageIfAvailable(scan) {
            return result
        }
        return Array(text.utf8).withUnsafeBufferPointer(scan)
    }

    private func wrap(_ body: String, appearance: HTMLBubbleAppearance) -> String {
        if HTMLBubbleState.containsBodyTag(body) {
            return body.drop(while: { $0.isWhitespace }).range(of: "<!doctype", options: [.caseInsensitive, .anchored]) == nil ? "<!doctype html>" + body : body
        }
        var classes = [appearance.dark ? "lc-dark" : "lc-light", outgoing ? "lc-out" : "lc-in"]
        classes.append(contentsOf: keys.map { "on-\($0)" })
        return "<!doctype html><body class=\"\(classes.joined(separator: " "))\">" + body
    }

    public static func parseChatLink(_ url: String) -> (String, [String: String])? {
        guard url.hasPrefix("chat:") else {
            return nil
        }
        let rest = "chat://x/" + url.dropFirst(5)
        let components = URLComponents(string: rest) ?? rest.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap { URLComponents(string: $0) }
        guard let components = components else {
            return nil
        }
        var params: [String: String] = [:]
        for item in components.queryItems ?? [] {
            params[item.name] = item.value ?? ""
        }
        let command = (components.path as NSString).lastPathComponent
        return (command, params)
    }

    public static func escape(_ text: String) -> String {
        return text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\n", with: "<br>")
    }

    private static let styleRegex = try? NSRegularExpression(pattern: "<(style|script)[^>]*>[\\s\\S]*?</\\1>", options: [.caseInsensitive])
    private static let tagRegex = try? NSRegularExpression(pattern: "<[^>]*>", options: [])
    private static let spaceRegex = try? NSRegularExpression(pattern: "\\s+", options: [])

    public static func plainText(from html: String) -> String {
        var text = html
        for regex in [styleRegex, tagRegex] {
            if let regex = regex {
                text = regex.stringByReplacingMatches(in: text, options: [], range: NSRange(text.startIndex..., in: text), withTemplate: " ")
            }
        }
        let entities: [(String, String)] = [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")]
        for (entity, value) in entities {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        if let regex = spaceRegex {
            text = regex.stringByReplacingMatches(in: text, options: [], range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let widgetRegex = try? NSRegularExpression(pattern: "^\\s*(?:<!--[\\s\\S]*?-->\\s*|<(style|script)\\b[^>]*>[\\s\\S]*?</\\1\\s*>\\s*)*<[a-zA-Z][^>]*\\bclass\\s*=\\s*[\"'](?:[^\"']*\\s)?widget(?:\\s[^\"']*)?[\"']", options: [.caseInsensitive])

    public static func isWidget(_ html: String) -> Bool {
        guard let regex = widgetRegex else {
            return false
        }
        return regex.firstMatch(in: html, options: [], range: NSRange(html.startIndex..., in: html)) != nil
    }

    public static func looksLikeHTML(_ text: String) -> Bool {
        return text.range(of: "<[a-zA-Z!/][^>]*>", options: .regularExpression) != nil
    }
}

enum HTMLBubbleUserAction {
    static let inputWindow: CFTimeInterval = 2
    static let minimumInterval: CFTimeInterval = 0.7
    private static var lastAllowed: CFTimeInterval = -.infinity
    static var inputAge: () -> CFTimeInterval = { secondsSinceUserInput }

    static var secondsSinceUserInput: CFTimeInterval {
        let types: [CGEventType] = [.leftMouseUp, .keyDown, .rightMouseUp, .otherMouseUp]
        return types.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? .infinity
    }

    static func allow(now: CFTimeInterval, sinceInput: CFTimeInterval = secondsSinceUserInput) -> Bool {
        assert(Thread.isMainThread)
        guard sinceInput >= 0, sinceInput <= inputWindow, now - lastAllowed >= minimumInterval else {
            return false
        }
        lastAllowed = now
        return true
    }

    static func reset() {
        lastAllowed = -.infinity
    }
}

public struct HTMLTwidgetResize: Equatable {
    public let unchangedTop: CGFloat
    public let unchangedBottom: CGFloat
    public let pointerFrom: CGFloat?
    public let pointerTo: CGFloat?
    public let keepsBottom: Bool
}
