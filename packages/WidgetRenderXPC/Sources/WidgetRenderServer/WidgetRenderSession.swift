import LoomAssetServer
import LoomAssetWire
import AppKit
import LiteHTML
import QuartzCore
import TwidgetRenderer
import WidgetRenderXPC
import WidgetSandbox

final class WidgetRenderSession: NSObject, WidgetRenderServiceXPC {
    private var client: WidgetRenderClientXPC?
    private var generation = 0
    private var sizes = 0
    private let permitted: Bool
    private var renderer: LiteHTMLWidgetRenderer?
    private var stage: WidgetRenderStage?
    private var ring: WidgetFrameRing?
    private var timer: Timer?
    private var timerDue: CFTimeInterval = .infinity
    private var visible = true
    private var settings = WidgetRenderSettings()
    private var lastState = WidgetRenderState()
    private var pressed: NSView?
    private var produced = false
    private(set) var waitsForContent = true
    private var startupTaskDepth = 0
    private var startupHasOperations = false
    private var lastFrame: CFTimeInterval = 0
    private var trimTimer: Timer?
    private var blockedSince: CFTimeInterval?
    private var lastInput: CFTimeInterval = 0
    private var idleTimer: Timer?
    private var idleTrimArmed = false
    private var lastRendered: CFTimeInterval = 0
    static let idleTrimDelay: TimeInterval = 2
    static let ambientFrameRate = 60
    static let interactiveWindow: CFTimeInterval = 1
    private var tilesAwaited: (since: CFTimeInterval, limit: CFTimeInterval)? = (CACurrentMediaTime(), WidgetRenderSession.firstTilesLimit)
    static let firstTilesLimit: CFTimeInterval = 1
    static let shownTilesLimit: CFTimeInterval = 0.3
    static let trimDelay: TimeInterval = 1
    private var destroyed = false
    private var placeholders: [String: CALayer] = [:]
    private var placed: [String: Bool] = [:]
    private var lastSurfaces: [WidgetRemoteSurface]?

    private static let aliveLock = NSLock()
    private static var aliveCount = 0
    static var alive: Int {
        aliveLock.lock()
        defer { aliveLock.unlock() }
        return aliveCount
    }

    private static func count(_ delta: Int) {
        aliveLock.lock()
        aliveCount += delta
        aliveLock.unlock()
    }

    init(client: WidgetRenderClientXPC?, permitted: Bool) {
        self.client = client
        self.permitted = permitted
        super.init()
        WidgetRenderSession.count(1)
    }

    deinit {
        WidgetRenderSession.count(-1)
    }

    private func onMain(_ body: @escaping (WidgetRenderSession) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.destroyed else {
                return
            }
            let finish = WidgetNativeWatchdog.shared.begin()
            defer { finish() }
            body(self)
        }
    }

    func open(theme: String, width: Double, scale: Double, settings: Data, reply: @escaping (String?) -> Void) {
        guard theme.utf8.count <= 64, settings.count <= WidgetRenderXPCInterface.maxStateBytes else { return reply("invalid widget settings") }
        let decoded = WidgetRenderXPCInterface.decode(WidgetRenderSettings.self, from: settings) ?? WidgetRenderSettings()
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.destroyed else {
                return reply("the widget render session is closed")
            }
            let finish = WidgetNativeWatchdog.shared.begin()
            defer { finish() }
            reply(self.start(theme: theme, width: width, scale: scale, settings: decoded))
        }
    }

    private func start(theme: String, width: Double, scale: Double, settings: WidgetRenderSettings) -> String? {
        guard permitted else {
            return "the widget render service is not sandboxed"
        }
        guard renderer == nil else {
            return "the widget render session is already open"
        }
        guard width.isFinite, width > 0, width <= 4096, scale.isFinite, scale >= 1, scale <= 4 else {
            return "invalid widget size"
        }
        guard let ring = WidgetFrameRing() else {
            return "no GPU for widget frames"
        }
        let renderer = LiteHTMLWidgetRenderer(theme: theme, width: CGFloat(width), selectsTextByDefault: settings.selectsTextByDefault)
        WidgetRenderSession.configureWatchdog(renderer)
        self.renderer = renderer
        _ = WidgetRenderSession.menus
        WidgetRenderSession.menuOwners.setObject(self, forKey: renderer.view)
        self.ring = ring
        self.settings = settings
        apply(settings)
        renderer.onMessage = { [weak self] json in
            guard let self = self, !self.destroyed else {
                return
            }
            let limits = LoomAssetValuePayload.Limits.widgetRenderMessage
            guard json.utf8.count <= limits.inputBytes,
                  let value = try? LoomAssetJSONParser.parse(Data(json.utf8), limits: limits, requiresRecord: true),
                  case let .record(fields) = value, case let .string(type)? = fields["type"],
                  let payload = try? LoomAssetValuePayload.encode(value, limits: limits) else { return }
            if type == "size" || type == "resize" {
                self.pushState()
            }
            if type == "size" {
                self.sizes += 1
            }
            self.client?.preparedMessage(payload, sourceBytes: json.utf8.count)
        }
        renderer.onDiag = { [weak self] kind, detail in
            self?.client?.diag(kind, detail: detail)
        }
        renderer.onTextSelectionChange = { [weak self] _ in
            self?.pushState()
        }
        let height = max(1, renderer.view.frame.height)
        let stage = WidgetRenderStage(content: renderer.view, size: CGSize(width: width, height: height), scale: CGFloat(scale))
        self.stage = stage
        announce(ring.resize(pixelWidth: stage.pixelSize.width, pixelHeight: stage.pixelSize.height))
        observe()
        noteVisibility()
        return nil
    }

    private static let menuOwners = NSMapTable<NSView, WidgetRenderSession>.weakToWeakObjects()

    private static let menus: Void = {
        WidgetRendererEnvironment.presentMenu = { items, anchor, view, _, completion in
            var current: NSView? = view
            while let candidate = current {
                if let session = menuOwners.object(forKey: candidate), let root = session.renderer?.view {
                    session.presentMenu(items, anchor: view.convert(anchor, to: root), in: root, completion: completion)
                    return
                }
                current = candidate.superview
            }
            completion(nil)
        }
    }()

    private func presentMenu(_ items: [WidgetMenuItem], anchor: CGRect, in root: NSView, completion: @escaping (Int?) -> Void) {
        guard let client = client, !destroyed, !items.isEmpty, items.count <= WidgetRemoteMenu.maxItems else {
            return completion(nil)
        }
        let top = root.isFlipped ? anchor.minY : root.bounds.height - anchor.maxY
        let remote = WidgetRemoteMenu(items: items.map { item in
            let kind: WidgetRemoteMenu.Kind
            switch item.kind {
            case .option:
                kind = .option
            case .header:
                kind = .header
            case .separator:
                kind = .separator
            }
            return WidgetRemoteMenu.Item(kind: kind, title: String(item.title.prefix(WidgetRemoteMenu.maxTitle)), enabled: item.enabled, selected: item.selected)
        }, x: Double(anchor.minX), top: Double(top), width: Double(anchor.width), height: Double(anchor.height))
        client.menu(WidgetRenderReplyEncoder.encode(remote)) { [weak self] choice in
            DispatchQueue.main.async {
                guard let self = self, !self.destroyed else {
                    return
                }
                let finish = WidgetNativeWatchdog.shared.begin()
                defer { finish() }
                completion(choice >= 0 && choice < items.count ? choice : nil)
            }
        }
    }

    private func apply(_ settings: WidgetRenderSettings) {
        let matrix = WidgetColorMatrix.validated(settings.colorMatrix)
        if let ring = ring, ring.colorMatrix != matrix {
            ring.colorMatrix = matrix
            ring.invalidate()
            scheduleAnimationFrame(CACurrentMediaTime())
        }
        guard let renderer = renderer else {
            return
        }
        if renderer.preparesOffscreen != settings.preparesOffscreen {
            renderer.preparesOffscreen = settings.preparesOffscreen
        }
        if renderer.keepsTilesWhileHidden != settings.keepsTilesWhileHidden {
            renderer.keepsTilesWhileHidden = settings.keepsTilesWhileHidden
        }
        if renderer.prefersBottomResize != settings.prefersBottomResize {
            renderer.prefersBottomResize = settings.prefersBottomResize
        }
        if let rgba = settings.selectionColor, rgba.count == 4, rgba.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) {
            renderer.textSelectionColor = NSColor(srgbRed: CGFloat(rgba[0]), green: CGFloat(rgba[1]), blue: CGFloat(rgba[2]), alpha: CGFloat(rgba[3]))
        }
        let anchor = settings.resizeAnchor.flatMap(WidgetResizeAnchor.init(rawValue:))
        if renderer.resizeAnchor != anchor {
            renderer.resizeAnchor = anchor
        }
        hostSurfaces(settings.hostsSurfaces)
    }

    private func hostSurfaces(_ hosts: Bool) {
        guard let renderer = renderer, hosts != (renderer.surfaceLayer != nil) else {
            return
        }
        if hosts {
            renderer.surfaceLayout = { [weak self] token, size, _, active in
                self?.surfaceLaidOut(token, size: size, active: active)
            }
            renderer.surfaceLayer = { [weak self] token in
                self?.placeholder(token)
            }
        } else {
            renderer.surfaceLayer = nil
            renderer.surfaceLayout = nil
            placeholders.removeAll()
            placed.removeAll()
            reportSurfaces()
        }
    }

    private func placeholder(_ token: String) -> CALayer? {
        guard !destroyed else {
            return nil
        }
        if let existing = placeholders[token] {
            return existing
        }
        guard placeholders.count < WidgetRenderXPCInterface.maxSurfaces else {
            return nil
        }
        let layer = CALayer()
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull()]
        placeholders[token] = layer
        return layer
    }

    private func surfaceLaidOut(_ token: String, size: CGSize, active: Bool) {
        if size.width < 1 || size.height < 1 {
            placed[token] = nil
            placeholders[token] = nil
        } else if placeholders[token] != nil {
            placed[token] = active
        }
        DispatchQueue.main.async { [weak self] in
            self?.reportSurfaces()
        }
    }

    private func reportSurfaces() {
        guard !destroyed, let stage = stage else {
            return
        }
        let surfaces = placed.keys.sorted().compactMap { token -> WidgetRemoteSurface? in
            guard let layer = placeholders[token], layer.superlayer != nil else {
                return nil
            }
            return WidgetRemoteSurface(token: token, rect: layer.frame, active: placed[token] ?? false)
        }
        let bounded = WidgetRemoteSurface.bounded(surfaces, within: stage.size)
        guard bounded != lastSurfaces else {
            return
        }
        lastSurfaces = bounded
        client?.surfaces(WidgetRenderReplyEncoder.encode(bounded))
    }

    private func announce(_ surfaces: [(Int, IOSurface)]) {
        if !surfaces.isEmpty {
            generation += 1
            client?.reset()
        }
        for (slot, surface) in surfaces {
            client?.surface(slot, surface: surface)
        }
        if !surfaces.isEmpty {
            produced = false
        }
    }

    private final class WeakSession {
        weak var session: WidgetRenderSession?

        init(_ session: WidgetRenderSession) {
            self.session = session
        }
    }

    private static var ticking: [WeakSession] = []
    private static var observer: CFRunLoopObserver?
    static var observing: Bool {
        return observer != nil
    }

    private func observe() {
        WidgetRenderSession.ticking.append(WeakSession(self))
        guard WidgetRenderSession.observer == nil else {
            return
        }
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 2_000_001) { _, _ in
            WidgetRenderSession.tickAll()
        }
        WidgetRenderSession.observer = observer
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private func stopObserving() {
        WidgetRenderSession.ticking.removeAll { $0.session == nil || $0.session === self }
        if WidgetRenderSession.ticking.isEmpty, let observer = WidgetRenderSession.observer {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
            WidgetRenderSession.observer = nil
        }
    }

    private static func tickAll() {
        let sessions = ticking
        guard !sessions.isEmpty else {
            return
        }
        let finish = WidgetNativeWatchdog.shared.begin()
        defer { finish() }
        for entry in sessions {
            entry.session?.tick()
        }
    }

    private func tickGuarded() {
        let finish = WidgetNativeWatchdog.shared.begin()
        defer { finish() }
        tick()
    }

    private func tick() {
        guard !waitsForContent, !destroyed, visible || !produced, let ring = ring, let stage = stage, let root = stage.root else {
            return
        }
        let now = CACurrentMediaTime()
        let display = min(240, max(30, settings.frameRate))
        let rate = now - lastInput < WidgetRenderSession.interactiveWindow ? display : min(display, WidgetRenderSession.ambientFrameRate)
        let interval = 1.0 / Double(rate)
        if let awaited = tilesAwaited {
            if renderer?.isPrepared == true || now - awaited.since > awaited.limit {
                tilesAwaited = nil
            } else {
                scheduleAnimationFrame(now + WidgetRenderSession.retryDelay * 2)
                return
            }
        }
        if produced, now - lastFrame < interval * 0.9 {
            scheduleAnimationFrame(lastFrame + interval)
            return
        }
        guard ring.needsRender(root: root) else {
            blockedSince = nil
            scheduleAnimationFrame(ring.nextFrameTime)
            return
        }
        let generation = self.generation
        let size = stage.size
        let top = stage.top
        let sizes = self.sizes
        let finish = WidgetNativeWatchdog.shared.begin()
        defer { finish() }
        let outcome = ring.render(root: root) { [weak self] rendered in
            guard let self = self, !self.destroyed, self.generation == generation else {
                return
            }
            self.produced = true
            self.client?.frame(rendered.number, slot: rendered.slot, width: Double(size.width), height: Double(size.height), top: Double(top), sizes: sizes)
        }
        if outcome == .idle {
            WidgetRenderSession.emptyRenders += 1
        }
        if outcome == .rendered {
            lastFrame = max(lastFrame + interval, now - interval)
            scheduleIdleTrim(now)
        }
        if outcome == .blocked {
            blockedSince = blockedSince ?? now
        } else {
            blockedSince = nil
        }
        if outcome == .blocked, ring.slots.count < WidgetRenderXPCInterface.initialSlots || (blockedSince.map { now - $0 > max(interval * 3, 0.025) } ?? false), let (slot, surface) = ring.grow() {
            blockedSince = nil
            client?.surface(slot, surface: surface)
            DispatchQueue.main.async { [weak self] in
                self?.tickGuarded()
            }
        } else if outcome == .blocked {
            scheduleAnimationFrame(CACurrentMediaTime() + WidgetRenderSession.retryDelay)
        } else {
            scheduleAnimationFrame(ring.nextFrameTime)
        }
    }

    static let retryDelay: CFTimeInterval = 0.004

    private func scheduleIdleTrim(_ now: CFTimeInterval) {
        lastRendered = now
        if let idleTimer = idleTimer {
            if !idleTrimArmed {
                idleTrimArmed = true
                idleTimer.fireDate = Date(timeIntervalSinceNow: WidgetRenderSession.idleTrimDelay)
            }
            return
        }
        let timer = Timer(timeInterval: WidgetRenderSession.idleTrimDelay, repeats: true) { [weak self] timer in
            self?.idleTrimFired(timer)
        }
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer
        idleTrimArmed = true
    }

    private func idleTrimFired(_ timer: Timer) {
        guard !destroyed else {
            return
        }
        let remaining = lastRendered + WidgetRenderSession.idleTrimDelay - CACurrentMediaTime()
        if remaining > 0.001 {
            timer.fireDate = Date(timeIntervalSinceNow: remaining)
            return
        }
        idleTrimArmed = false
        timer.fireDate = .distantFuture
        guard let ring = ring, let (slot, surface) = ring.trimToShown() else {
            return
        }
        generation += 1
        client?.reset()
        client?.surface(slot, surface: surface)
    }

    private func scheduleAnimationFrame(_ time: CFTimeInterval) {
        guard time.isFinite, visible else {
            return
        }
        let now = CACurrentMediaTime()
        let due = max(now + WidgetRenderSession.retryDelay, time)
        if timer != nil, timerDue <= due {
            return
        }
        timer?.invalidate()
        let timer = Timer(timeInterval: due - now, repeats: false) { [weak self] _ in
            guard let self = self else {
                return
            }
            self.timer = nil
            self.timerDue = .infinity
            self.tickGuarded()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        timerDue = due
    }

    private func pushState() {
        guard let renderer = renderer else {
            return
        }
        let diff = renderer.lastResizeDiff.map {
            WidgetRemoteResizeDiff(oldHeight: Double($0.oldHeight), newHeight: Double($0.newHeight), unchangedTop: Double($0.unchangedTop), unchangedBottom: Double($0.unchangedBottom), pointerFrom: $0.pointerFrom.map(Double.init), pointerTo: $0.pointerTo.map(Double.init), keepsBottom: $0.keepsBottom)
        }
        let selected = renderer.selectedText
        let state = WidgetRenderState(hasSelection: selected != nil, selectedText: selected, resizeDiff: diff).bounded
        guard state != lastState else {
            return
        }
        lastState = state
        client?.state(WidgetRenderReplyEncoder.encode(state))
    }

    func prewarm(width: Double, scale: Double) {
        guard permitted, width.isFinite, width > 0, width <= 4096, scale.isFinite, scale >= 1, scale <= 4 else {
            return
        }
        DispatchQueue.main.async {
            WidgetRenderSession.warm(width: CGFloat(width), scale: CGFloat(scale))
        }
    }

    private static var warmed = false
    private static var visibleSessions = Set<ObjectIdentifier>()
    private static var purgeTimer: Timer?
    private static var pressure: DispatchSourceMemoryPressure?
    static var purgeDelay: TimeInterval = 5
    static private(set) var purges = 0
    static private(set) var emptyRenders = 0

    private func noteVisibility() {
        let key = ObjectIdentifier(self)
        if visible && !destroyed && renderer != nil {
            WidgetRenderSession.visibleSessions.insert(key)
        } else {
            WidgetRenderSession.visibleSessions.remove(key)
        }
        WidgetRenderSession.schedulePurge()
    }

    private static func schedulePurge() {
        watchMemoryPressure()
        purgeTimer?.invalidate()
        purgeTimer = nil
        guard visibleSessions.isEmpty else {
            return
        }
        let timer = Timer(timeInterval: purgeDelay, repeats: false) { _ in
            if visibleSessions.isEmpty {
                purgeCaches()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        purgeTimer = timer
    }

    static func purgeCaches() {
        let finish = WidgetNativeWatchdog.shared.begin()
        defer { finish() }
        purges += 1
        LHDocument.purgeCaches()
        WidgetSurfacePool.shared.purge()
    }

    private static func watchMemoryPressure() {
        guard pressure == nil else {
            return
        }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler {
            purgeCaches()
        }
        source.resume()
        pressure = source
    }

    private static func warm(width: CGFloat, scale: CGFloat) {
        let finish = WidgetNativeWatchdog.shared.begin()
        defer { finish() }
        guard !warmed else {
            return
        }
        warmed = true
        WidgetRendererWarmup.prewarm(scale: scale, width: width)
        _ = WidgetFrameRing()
        let renderer = LiteHTMLWidgetRenderer(theme: "light", width: width, selectsTextByDefault: true)
        configureWatchdog(renderer)
        renderer.load()
        renderer.scheduleAfter(1) {
            renderer.destroy()
        }
    }

    private static func configureWatchdog(_ renderer: LiteHTMLWidgetRenderer) {
        renderer.operationWatchdog = { WidgetNativeWatchdog.shared.begin() }
        renderer.schedule = { block in
            DispatchQueue.main.async {
                let finish = WidgetNativeWatchdog.shared.begin()
                defer { finish() }
                block()
            }
        }
        renderer.scheduleAfter = { delay, block in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                let finish = WidgetNativeWatchdog.shared.begin()
                defer { finish() }
                block()
            }
        }
    }

    func load() {
        onMain { $0.renderer?.load() }
    }

    func send(_ json: String) {
        guard json.utf8.count <= WidgetRenderXPCInterface.maxMessageBytes else {
            return
        }
        onMain { session in
            if session.waitsForContent {
                switch WidgetRenderSession.startupMessageType(json) {
                case "beginTask":
                    session.startupTaskDepth += 1
                case "endTask":
                    session.startupTaskDepth = max(0, session.startupTaskDepth - 1)
                    if session.startupTaskDepth == 0, session.startupHasOperations { session.waitsForContent = false }
                case "ops":
                    session.startupHasOperations = true
                    if session.startupTaskDepth == 0 { session.waitsForContent = false }
                case "query":
                    session.waitsForContent = false
                default:
                    break
                }
            }
            session.renderer?.send(json)
        }
    }

    private static func startupMessageType(_ json: String) -> String? {
        for type in ["beginTask", "endTask", "ops", "query"] {
            if json.hasPrefix("{\"type\":\"\(type)\"") { return type }
        }
        return ((try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any])?["type"] as? String
    }

    func setTheme(_ theme: String) {
        guard theme.utf8.count <= 64 else { return }
        onMain { $0.renderer?.setTheme(theme) }
    }

    func setVisible(_ visible: Bool) {
        onMain { session in
            session.visible = visible
            session.noteVisibility()
            session.renderer?.setVisible(visible)
            session.trimTimer?.invalidate()
            session.trimTimer = nil
            if visible {
                if session.produced {
                    session.tilesAwaited = (CACurrentMediaTime(), WidgetRenderSession.shownTilesLimit)
                }
                if let stage = session.stage, let ring = session.ring, ring.isEmpty {
                    session.announce(ring.resize(pixelWidth: stage.pixelSize.width, pixelHeight: stage.pixelSize.height))
                }
                session.ring?.invalidate()
            } else {
                let timer = Timer(timeInterval: WidgetRenderSession.trimDelay, repeats: false) { [weak session] _ in
                    guard let session = session, !session.visible, let ring = session.ring, !ring.isEmpty else {
                        return
                    }
                    ring.release()
                    session.generation += 1
                    session.client?.reset()
                }
                RunLoop.main.add(timer, forMode: .common)
                session.trimTimer = timer
            }
        }
    }

    func setSize(width: Double, height: Double, scale: Double) {
        guard width.isFinite, height.isFinite, scale.isFinite, width > 0, height > 0, width <= 4096, height <= WidgetRenderXPCInterface.maxHeight, scale >= 1, scale <= 4 else {
            return
        }
        onMain { session in
            guard let stage = session.stage, let ring = session.ring else {
                return
            }
            if stage.resize(CGSize(width: width, height: height), scale: CGFloat(scale)) {
                session.canvasChanged(stage, ring: ring)
            }
        }
    }

    func setViewport(top: Double, height: Double) {
        let limit = WidgetRenderXPCInterface.maxHeight
        guard top.isFinite, height.isFinite, top > -limit, top <= limit, height > 0, height <= limit else {
            return
        }
        onMain { session in
            guard let stage = session.stage, let ring = session.ring else {
                return
            }
            if stage.setViewport(top: CGFloat(top), height: CGFloat(height)) {
                session.canvasChanged(stage, ring: ring)
            }
        }
    }

    private func canvasChanged(_ stage: WidgetRenderStage, ring: WidgetFrameRing) {
        if !visible && produced {
            guard !ring.isEmpty else {
                return
            }
            ring.release()
            generation += 1
            client?.reset()
            return
        }
        announce(ring.resize(pixelWidth: stage.pixelSize.width, pixelHeight: stage.pixelSize.height))
        ring.invalidate()
    }

    func update(settings: Data) {
        guard let decoded = WidgetRenderXPCInterface.decode(WidgetRenderSettings.self, from: settings) else {
            return
        }
        onMain { session in
            session.settings = decoded
            session.apply(decoded)
        }
    }

    func input(_ event: Data) {
        guard let input = WidgetRenderXPCInterface.decode(WidgetRemoteInput.self, from: event) else {
            return
        }
        onMain { $0.dispatch(input) }
    }

    func shown(frame: Int) {
        onMain { session in
            guard let ring = session.ring else {
                return
            }
            ring.shownFrame(frame)
            if ring.pending {
                session.tick()
            }
        }
    }

    func ask(_ request: Data, reply: @escaping (Data) -> Void) {
        guard let ask = WidgetRenderXPCInterface.decode(WidgetRemoteAsk.self, from: request) else {
            return reply(WidgetRenderReplyEncoder.encode(WidgetRemoteAnswer(ok: false)))
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.destroyed, let renderer = self.renderer else {
                return reply(WidgetRenderReplyEncoder.encode(WidgetRemoteAnswer(ok: false)))
            }
            let finish = WidgetNativeWatchdog.shared.begin()
            defer { finish() }
            reply(WidgetRenderReplyEncoder.encode(self.answer(ask, renderer: renderer)))
        }
    }

    private func answer(_ ask: WidgetRemoteAsk, renderer: LiteHTMLWidgetRenderer) -> WidgetRemoteAnswer {
        if ask.call == .agentClick || ask.call == .agentPress {
            lastInput = CACurrentMediaTime()
        }
        switch ask.call {
        case .agentState:
            let state = renderer.agentState()
            guard JSONSerialization.isValidJSONObject(state),
                  let data = try? JSONSerialization.data(withJSONObject: state),
                  let payload = WidgetRenderReplyEncoder.prepareJSON(data) else {
                return WidgetRemoteAnswer(ok: false)
            }
            return WidgetRemoteAnswer(ok: true, agentStatePayload: payload)
        case .agentClick:
            let point = ask.element.flatMap { renderer.agentPoint(element: $0) } ?? (ask.element == nil ? ask.x.flatMap { x in ask.y.map { CGPoint(x: x, y: $0) } } : nil)
            guard let target = point, renderer.agentClick(at: target) else {
                return WidgetRemoteAnswer(ok: false)
            }
            return WidgetRemoteAnswer(ok: true, x: Double(target.x), y: Double(target.y))
        case .agentPress:
            let keys = (ask.keys ?? []).prefix(64).compactMap { WidgetAgentKey(key: $0) }
            return WidgetRemoteAnswer(ok: true, count: keys.filter { renderer.agentPress($0) }.count)
        case .clearSelection:
            renderer.clearTextSelection()
            pushState()
            return WidgetRemoteAnswer(ok: true)
        case .menuClick:
            guard let stage = stage, let x = ask.x, let y = ask.y, x.isFinite, y.isFinite else {
                return WidgetRemoteAnswer(ok: false)
            }
            lastInput = CACurrentMediaTime()
            let location = stage.windowPoint(CGPoint(x: x, y: y))
            guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: stage.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else {
                return WidgetRemoteAnswer(ok: false)
            }
            return WidgetRemoteAnswer(ok: renderer.menuClick(atWindowPoint: location, event: event))
        case .stats:
            let stats: [String: Any] = [
                "layoutCount": renderer.layoutCount,
                "layoutMilliseconds": renderer.layoutMilliseconds,
                "drawCount": renderer.drawCount,
                "drawMilliseconds": renderer.drawMilliseconds,
                "tileDebug": renderer.tileDebug,
                "compositedCount": renderer.compositedCount,
                "framesRendered": ring?.rendered ?? 0,
                "framesSkipped": ring?.skipped ?? 0,
                "frameRate": settings.frameRate,
            ]
            let data = (try? JSONSerialization.data(withJSONObject: stats)) ?? Data()
            return WidgetRemoteAnswer(ok: true, json: String(decoding: data, as: UTF8.self))
        }
    }

    private func dispatch(_ input: WidgetRemoteInput) {
        guard let stage = stage, input.x.isFinite, input.y.isFinite else {
            return
        }
        lastInput = CACurrentMediaTime()
        let location = stage.windowPoint(CGPoint(x: input.x, y: input.y))
        let flags = NSEvent.ModifierFlags(rawValue: input.modifiers).intersection([.shift, .control, .option, .command, .capsLock])
        let number = stage.window.windowNumber
        let time = ProcessInfo.processInfo.systemUptime
        func mouse(_ type: NSEvent.EventType) -> NSEvent? {
            return NSEvent.mouseEvent(with: type, location: location, modifierFlags: flags, timestamp: time, windowNumber: number, context: nil, eventNumber: 0, clickCount: max(0, min(input.clickCount, 3)), pressure: type == .leftMouseUp || type == .mouseMoved ? 0 : 1)
        }
        switch input.kind {
        case .down:
            let target = stage.hit(location)
            pressed = target
            if let event = mouse(.leftMouseDown) {
                target?.mouseDown(with: event)
            }
            pushState()
        case .drag:
            if let event = mouse(.leftMouseDragged) {
                (pressed ?? stage.hit(location))?.mouseDragged(with: event)
            }
        case .up:
            let target = pressed ?? stage.hit(location)
            pressed = nil
            if let event = mouse(.leftMouseUp) {
                target?.mouseUp(with: event)
            }
            pushState()
        case .move:
            if let event = mouse(.mouseMoved) {
                stage.hit(location)?.mouseMoved(with: event)
            }
        case .exit:
            if let event = NSEvent.enterExitEvent(with: .mouseExited, location: location, modifierFlags: flags, timestamp: time, windowNumber: number, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil) {
                for view in WidgetRenderSession.descendants(of: stage.content) {
                    view.mouseExited(with: event)
                }
            }
        case .scroll:
            guard input.deltaX.isFinite, input.deltaY.isFinite, let cgEvent = CGEvent(scrollWheelEvent2Source: nil, units: input.precise ? .pixel : .line, wheelCount: 2, wheel1: Int32(min(Double(Int32.max), max(Double(Int32.min), input.deltaY.rounded()))), wheel2: Int32(min(Double(Int32.max), max(Double(Int32.min), input.deltaX.rounded()))), wheel3: 0) else {
                return
            }
            cgEvent.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: input.deltaY)
            cgEvent.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: input.deltaX)
            cgEvent.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: input.deltaY)
            cgEvent.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: input.deltaX)
            cgEvent.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(min(input.phase, 255)))
            cgEvent.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(min(input.momentumPhase, 255)))
            cgEvent.setIntegerValueField(.scrollWheelEventIsContinuous, value: input.precise ? 1 : 0)
            cgEvent.location = CGPoint(x: stage.window.frame.minX + location.x, y: (NSScreen.screens.first?.frame.height ?? 0) - (stage.window.frame.minY + location.y))
            if let event = NSEvent(cgEvent: cgEvent) {
                stage.hit(location)?.scrollWheel(with: event)
            }
        }
    }

    private static func descendants(of view: NSView) -> [NSView] {
        return [view] + view.subviews.flatMap { descendants(of: $0) }
    }

    func destroy() {
        DispatchQueue.main.async {
            self.destroyOnMain()
        }
    }

    func destroyOnMain() {
        let finish = WidgetNativeWatchdog.shared.begin()
        defer { finish() }
        guard !destroyed else {
            return
        }
        destroyed = true
        timer?.invalidate()
        timer = nil
        trimTimer?.invalidate()
        trimTimer = nil
        idleTimer?.invalidate()
        idleTimer = nil
        stopObserving()
        renderer?.onMessage = nil
        renderer?.onDiag = nil
        renderer?.onTextSelectionChange = nil
        renderer?.surfaceLayer = nil
        renderer?.surfaceLayout = nil
        placeholders.removeAll()
        placed.removeAll()
        renderer?.destroy()
        renderer = nil
        stage?.close()
        stage = nil
        ring = nil
        client = nil
        noteVisibility()
    }
}
