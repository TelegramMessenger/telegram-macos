import Foundation
import LoomAssetWire
@_spi(WidgetRenderXPC) import PlatformMac
import PlatformServices
@_spi(WidgetRenderXPC) import WidgetRenderContract
import WidgetSandbox
import WidgetSandboxProtocol

public typealias WidgetSurfaceAllocation = RetainedWidgetSurface

@_spi(WidgetRenderServer)
public extension WidgetSurfaceAllocation {
    static func makeFrame(width: Int, height: Int) -> PlatformWidgetFrameSurface? {
        Platform.current.compositor.makeWidgetSurface(width: width, height: height, pixelFormat: WidgetSurfaceLayout.bgraPixelFormat)
    }

    var frameInUse: Bool { surface.isInUse }

    func synchronizeFrame() -> Bool {
        surface.synchronize()
    }
}

public final class RemoteWidgetRenderer: Renderer, TaskRenderer, ParsedMessageRenderer, MainTimedRenderer {
    public static var channels: IsolatedChannels? = {
        let service = Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices/\(WidgetServiceHelper.name).xpc", isDirectory: true)
        return Bundle(url: service)?.bundleIdentifier.map { _ in WidgetServiceHelper.channels }
    }()

    public static var isAvailable: Bool {
        return channels != nil
    }

    private static var warmChannel: IsolatedChannel?
    static var hasWarmConnection: Bool { warmChannel?.isOpen == true }

    public static func dropWarmConnection() {
        precondition(Thread.isMainThread)
        warmChannel?.close()
        warmChannel = nil
    }

    public static func prewarm(width: CGFloat) {
        precondition(Thread.isMainThread)
        guard !hasWarmConnection, let channels else {
            return
        }
        let channel = channels.open(.renderer)
        warmChannel = channel
        WidgetRenderServiceChannel(channel).prewarm(width: Double(width), scale: Double(Platform.current.screens.main?.backingScaleFactor ?? 2))
    }

    public var onMessage: ((String) -> Void)?
    public var onParsedMessage: ((_ message: [String: Any], _ encoded: [String: String]) -> Void)?
    public var onDiag: ((String, String) -> Void)?
    public var onTextSelectionChange: ((Bool) -> Void)?
    public var onFrame: ((Int) -> Void)?
    public var onDied: ((String) -> Void)?

    let remoteView: PlatformRemoteWidgetView
    private var channel: IsolatedChannel!
    let receiver: Receiver
    private var proxy: WidgetRenderServiceChannel!
    private var settings: WidgetRenderSettings
    private var hostVisible = true
    private var sentVisible: Bool?
    private var sentGeometry: (width: Double, height: Double, scale: Double)?
    private var surfaces: [Int: WidgetSurfaceAllocation] = [:]
    private var clientFrames = WidgetClientFrames()
    private var shownAllocation: WidgetSurfaceAllocation?
    var shownSurface: PlatformWidgetFrameSurface? { shownAllocation?.surface }
    private var shownGeometry: WidgetFrameGeometry?
    var shownScale: CGFloat { shownGeometry?.scale ?? 1 }
    var shownTop: CGFloat { shownGeometry?.top ?? 0 }
    private var sentViewport: (top: Double, height: Double)?
    static let viewportStep: Double = 32
    static let menuClaimTimeout: TimeInterval = 0.15
    private var destroyed = false
    public private(set) var state = WidgetRenderState()
    public private(set) var framesShown = 0
    public private(set) var surfacesReceived = 0
    public private(set) var surfaceResets = 0
    var heldSurfaces: Int {
        return surfaces.count
    }
    public private(set) var deathReason: String?
    private lazy var fallbackHostedLayers = MacHostedLayers()
    private var selectionColor = Platform.current.application.systemColor(.selection, appearance: nil)
    private let placedSurfaces = WidgetHostedSurfaces<PlatformSurface>()
    private var reportedSurfaces: [WidgetRemoteSurface] = []
    private(set) var hostedSurfaces: [WidgetRemoteSurface] = []

    @_spi(WidgetRenderXPC) public func layerHostingChanged(_ enabled: Bool) {
        guard !destroyed else { return }
        updateSettings { $0.hostsSurfaces = enabled }
        if surfaceLayer == nil { place([]) }
    }

    public var surfaceLayout: ((String, CGSize, CGFloat, Bool) -> Void)?

    public convenience init?(theme: String, width: CGFloat, selectsTextByDefault: Bool = false) {
        guard let channels = RemoteWidgetRenderer.channels else { return nil }
        self.init(channels: channels, theme: theme, width: width, selectsTextByDefault: selectsTextByDefault)
    }

    init(channels: IsolatedChannels, theme: String, width: CGFloat, selectsTextByDefault: Bool) {
        precondition(Thread.isMainThread)
        self.settings = WidgetRenderSettings(selectsTextByDefault: selectsTextByDefault)
        let remoteView = Platform.current.makeRemoteWidgetView(width: width) ?? HeadlessRemoteWidgetView(width: width)
        self.remoteView = remoteView
        let receiver = Receiver()
        self.receiver = receiver
        let meter = MainTimeMeter(label: "render")
        self.mainMeter = meter
        receiver.owner = self
        channel = channels.open(.renderer, onMessage: receiver.receive, onEnd: { receiver.died("the widget render service stopped") })
        proxy = WidgetRenderServiceChannel(channel)
        receiver.channel = channel
        meter.onTrip = { [weak self] in
            self?.overloaded("the widget render service took too much of the main thread")
        }
        remoteView.viewportThreshold = WidgetRenderXPCInterface.windowThreshold
        remoteView.onGeometryChanged = { [weak self] in self?.geometryChanged() }
        remoteView.onViewportChanged = { [weak self] in self?.viewportChanged() }
        remoteView.onVisibilityChanged = { [weak self] in self?.visibilityChanged() }
        remoteView.onInput = { [weak self] input in self?.input(WidgetRemoteInput(input)) }
        remoteView.onMenuClick = { [weak self] x, y, passThrough in
            guard let self else {
                passThrough()
                return
            }
            self.ask(WidgetRemoteAsk(call: .menuClick, x: x, y: y), timeout: RemoteWidgetRenderer.menuClaimTimeout) { [weak self] answer in
                guard !answer.ok else {
                    return
                }
                self?.revokeMenuGrant()
                passThrough()
            }
        }
        remoteView.shouldScroll = { [weak self] point in self?.scrolls(at: point) == true }
        let scale = Double(Platform.current.screens.main?.backingScaleFactor ?? 2)
        let opened = OpenOnce()
        let openTimeoutWork = DispatchWorkItem {
            if opened.claim() {
                receiver.died("the widget render service did not answer")
            }
        }
        self.openTimeoutWork = openTimeoutWork
        proxy.open(theme: theme, width: Double(width), scale: scale, settings: WidgetRenderXPCInterface.encode(settings)) { error in
            openTimeoutWork.cancel()
            guard opened.claim() else {
                return
            }
            if let error = error {
                receiver.died(error)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + WidgetRenderXPCInterface.openTimeout, execute: openTimeoutWork)
        geometryChanged()
    }

    private var openTimeoutWork: DispatchWorkItem?

    deinit {
        openTimeoutWork?.cancel()
        channel.close()
    }

    public func load() {
        proxy.load()
    }

    private let outbound = DispatchQueue(label: "widget.render.outbound", qos: .userInitiated)

    public func send(_ json: String) {
        guard !destroyed else {
            return
        }
        let proxy = self.proxy!
        outbound.async(execute: SandboxEngine.preservingRemoteCallback {
            proxy.send(json)
        })
    }

    public func beginTask() {
        send("{\"type\":\"beginTask\"}")
    }

    public func endTask() {
        send("{\"type\":\"endTask\"}")
    }

    public var mainMeter: MainTimeMeter?

    public func mainTimeTripped(_ reason: String) {
        overloaded(reason)
    }

    public func setTheme(_ theme: String) {
        proxy.setTheme(theme)
    }

    public func evaluate(_ script: String, completion: @escaping (String?) -> Void) {
        completion(nil)
    }

    static let maxSnapshotPixels = WidgetSnapshotLayout.maxPixels

    func snapshot<Image>(make: (Data, WidgetSnapshotLayout) -> Image?) -> Image? {
        guard let meter = mainMeter, Thread.isMainThread else { return copySnapshot(make: make) }
        var image: Image?
        meter.measure { image = copySnapshot(make: make) }
        return image
    }

    private func copySnapshot<Image>(make: (Data, WidgetSnapshotLayout) -> Image?) -> Image? {
        guard let allocation = shownAllocation, let geometry = shownGeometry,
              let layout = WidgetSnapshotLayout(allocation, geometry: geometry),
              let copied = allocation.surface.copyBytes(count: layout.byteCount) else { return nil }
        return make(copied, layout)
    }

    public func destroy() {
        guard !destroyed else {
            return
        }
        destroyed = true
        openTimeoutWork?.cancel()
        openTimeoutWork = nil
        proxy.destroy()
        onMessage = nil
        onParsedMessage = nil
        onDiag = nil
        onTextSelectionChange = nil
        onFrame = nil
        onDied = nil
        place([])
        surfaceLayer = nil
        surfaceLayout = nil
        heldRelease?.cancel()
        heldRelease = nil
        held = WidgetHeldSizes()
        surfaces.removeAll()
        clientFrames.resetSlots()
        shownAllocation = nil
        remoteView.clearContent()
        receiver.stop()
        contentTimer?.cancel()
        contentTimer = nil
        channel.close()
    }

    public var preparesOffscreen: Bool {
        get { settings.preparesOffscreen }
        set { updateSettings { $0.preparesOffscreen = newValue } }
    }

    public var keepsTilesWhileHidden: Bool {
        get { settings.keepsTilesWhileHidden }
        set { updateSettings { $0.keepsTilesWhileHidden = newValue } }
    }

    public var colorMatrix: [Double]? {
        get { settings.colorMatrix }
        set { updateSettings { $0.colorMatrix = newValue } }
    }

    public var resizeAnchor: WidgetResizeAnchor? {
        get { settings.resizeAnchor.flatMap(WidgetResizeAnchor.init(rawValue:)) }
        set { updateSettings { $0.resizeAnchor = newValue?.rawValue } }
    }

    private func updateSettings(_ change: (inout WidgetRenderSettings) -> Void) {
        var next = settings
        change(&next)
        guard next != settings else {
            return
        }
        settings = next
        proxy.update(settings: WidgetRenderXPCInterface.encode(next))
    }

    public func setVisible(_ visible: Bool) {
        hostVisible = visible
        visibilityChanged()
    }

    func visibilityChanged() {
        let visible = hostVisible && remoteView.windowVisible
        if !placedSurfaces.isEmpty {
            place(reportedSurfaces)
        }
        guard visible != sentVisible, visible || contentReady else {
            return
        }
        sentVisible = visible
        proxy.setVisible(visible)
    }

    private var backingScale: CGFloat { host.hostWindow?.backingScaleFactor ?? Platform.current.screens.main?.backingScaleFactor ?? 2 }

    func geometryChanged() {
        let rate = RemoteWidgetRenderer.frameRate(of: host.hostWindow.flatMap { Platform.current.screens.screen(for: $0.frame) } ?? Platform.current.screens.main)
        if rate != settings.frameRate {
            updateSettings { $0.frameRate = rate }
        }
        let size = host.bounds.size
        let scale = Double(backingScale)
        guard size.width > 0, size.height > 0 else {
            return
        }
        let geometry = (width: Double(size.width), height: Double(size.height), scale: scale)
        if let sent = sentGeometry, sent == geometry {
            viewportChanged()
            return
        }
        sentGeometry = geometry
        proxy.setSize(width: geometry.width, height: geometry.height, scale: geometry.scale)
        viewportChanged()
    }

    func viewportChanged() {
        guard !destroyed, let viewport = remoteView.viewport else { return }
        if let sent = sentViewport, abs(sent.top - viewport.top) < RemoteWidgetRenderer.viewportStep, abs(sent.height - viewport.height) < 1 {
            return
        }
        sentViewport = viewport
        proxy.setViewport(top: viewport.top, height: viewport.height)
    }

    static func frameRate(of screen: PlatformScreen?) -> Int {
        if #available(macOS 12.0, *), let rate = screen?.maximumFramesPerSecond, rate > 0 {
            return min(240, max(30, rate))
        }
        return 60
    }

    func input(_ input: WidgetRemoteInput) {
        guard !destroyed else {
            return
        }
        trust.receive(input.kind, now: ProcessInfo.processInfo.systemUptime)
        if let encoded = WidgetRenderWire.encodeInput(input) {
            proxy.input(encoded)
        }
    }

    func scrolls(at point: CGPoint) -> Bool {
        return containsHorizontalScrollRegion(at: point) || containsVerticalScrollRegion(at: point)
    }

    public func containsHorizontalScrollRegion(at point: CGPoint) -> Bool {
        return state.horizontalScrollRegions.contains { $0.covers(point) }
    }

    public func containsVerticalScrollRegion(at point: CGPoint) -> Bool {
        return state.verticalScrollRegions.contains { $0.covers(point) }
    }

    public var selectedText: String? {
        return state.selectedText
    }

    public func clearTextSelection() {
        ask(WidgetRemoteAsk(call: .clearSelection)) { _ in }
    }

    func setSelectionColor(_ rgba: [Double]) {
        updateSettings { $0.selectionColor = rgba }
    }

    public func ask(_ request: WidgetRemoteAsk, timeout: TimeInterval = 5, completion: @escaping (WidgetRemoteAnswer) -> Void) {
        guard !destroyed else {
            return completion(WidgetRemoteAnswer(ok: false))
        }
        switch request.call {
        case .agentClick:
            trust.receive(.down, now: ProcessInfo.processInfo.systemUptime)
        case .agentPress:
            trust.receiveKeys(now: ProcessInfo.processInfo.systemUptime)
        case .menuClick:
            trust.grantMenu(now: ProcessInfo.processInfo.systemUptime)
        default:
            break
        }
        let once = OpenOnce()
        let timeoutWork = DispatchWorkItem {
            if once.claim() {
                completion(WidgetRemoteAnswer(ok: false))
            }
        }
        proxy.ask(WidgetRenderXPCInterface.encode(request)) { data in
            timeoutWork.cancel()
            let answer = WidgetRenderXPCInterface.decodeReply(WidgetRemoteAnswer.self, from: data) ?? WidgetRemoteAnswer(ok: false)
            DispatchQueue.main.async {
                if once.claim() {
                    completion(answer)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: timeoutWork)
    }

    public func agentState(completion: @escaping ([String: Any]?) -> Void) {
        ask(WidgetRemoteAsk(call: .agentState)) { answer in
            guard answer.ok, let payload = answer.agentStatePayload,
                  let value = try? LoomAssetValuePayload.decode(payload, limits: .widgetRenderMessage),
                  let object = value.foundationObject as? [String: Any] else {
                return completion(nil)
            }
            completion(object)
        }
    }

    public func agentClick(element: Int?, point: CGPoint?, completion: @escaping (CGPoint?) -> Void) {
        ask(WidgetRemoteAsk(call: .agentClick, element: element, x: point.map { Double($0.x) }, y: point.map { Double($0.y) })) { answer in
            guard answer.ok, let x = answer.x, let y = answer.y else {
                return completion(nil)
            }
            completion(CGPoint(x: x, y: y))
        }
    }

    public func agentPress(keys: [String], completion: @escaping (Int) -> Void) {
        ask(WidgetRemoteAsk(call: .agentPress, keys: keys)) { answer in
            completion(answer.count ?? 0)
        }
    }

    private var held = WidgetHeldSizes<RendererInbound>()
    private var trust = WidgetInputTrust()
    private var contentReady = false
    private var contentTimer: DispatchWorkItem?
    static let contentSettle: TimeInterval = 0.25
    static let maxPlainMessageBytes = 1 << 20

    func revokeMenuGrant() {
        trust.revokeMenuGrant()
    }

    private var heldRelease: DispatchWorkItem?
    static let sizeHoldLimit: TimeInterval = 0.1

    fileprivate func received(message: RendererInbound) {
        guard !destroyed else {
            return
        }
        guard let message = admit(message, now: ProcessInfo.processInfo.systemUptime) else {
            onDiag?("render-service", "dropped an input event no press of the app's asked for")
            return
        }
        if message.type == "size" {
            held.hold(size: message)
            if heldRelease == nil {
                let release = DispatchWorkItem { [weak self] in
                    self?.heldRelease = nil
                    self?.releaseSizes()
                }
                heldRelease = release
                DispatchQueue.main.asyncAfter(deadline: .now() + RemoteWidgetRenderer.sizeHoldLimit, execute: release)
            }
            return
        }
        if message.isHostQueryAnswer, held.hold(answer: message) {
            return
        }
        deliver(message)
    }

    private func deliver(_ message: RendererInbound) {
        if let parsed = onParsedMessage {
            parsed(message.object, message.encoded)
        } else {
            onMessage?(message.json)
        }
    }

    func trusts(_ json: String) -> Bool {
        return admitted(json) == json
    }

    func admitted(_ json: String) -> String? {
        guard let message = RendererInbound(json: json) else {
            return nil
        }
        return admit(message, now: ProcessInfo.processInfo.systemUptime)?.json
    }

    func admit(_ message: RendererInbound, now: CFTimeInterval) -> RendererInbound? {
        switch trust.admit(type: message.type, eventType: message.eventType, trusted: message.trusted, now: now) {
        case .deliver:
            return message
        case .deliverUntrusted:
            return message.untrusted
        case .drop:
            return nil
        }
    }

    private func releaseSizes(upTo index: Int = .max) {
        let ready = held.releaseSizes(upTo: index)
        if held.isEmpty {
            heldRelease?.cancel()
            heldRelease = nil
        }
        for message in ready where !destroyed {
            deliver(message)
        }
        for answer in held.releaseAnswers() where !destroyed {
            deliver(answer)
        }
    }

    fileprivate func received(diag kind: String, detail: String) {
        onDiag?(kind, detail)
    }

    fileprivate func receivedReset() {
        surfaces.removeAll()
        clientFrames.resetSlots()
        surfaceResets += 1
    }

    fileprivate func received(allocation: WidgetSurfaceAllocation, slot: Int) {
        guard !destroyed, clientFrames.registerSlot(slot, pixelWidth: allocation.width, pixelHeight: allocation.height, bytesPerRow: allocation.bytesPerRow, allocationBytes: allocation.bytes) else { return }
        surfaces[slot] = allocation
        surfacesReceived += 1
    }

    fileprivate func received(frame number: Int, slot: Int, width: Double, height: Double, top: Double, sizes: Int) {
        guard !destroyed, let allocation = surfaces[slot],
              let geometry = clientFrames.acceptFrame(number: number, slot: slot, width: width, height: height, top: top, sizes: sizes) else {
            return
        }
        shownAllocation = allocation
        shownGeometry = geometry
        remoteView.show(surface: allocation.surface, scale: geometry.scale, frame: CGRect(origin: CGPoint(x: 0, y: geometry.top), size: geometry.surfaceSize))
        framesShown += 1
        if sizes > 0, !contentReady, contentTimer == nil {
            let timer = DispatchWorkItem { [weak self] in
                self?.contentTimer = nil
                self?.contentReady = true
                self?.visibilityChanged()
            }
            contentTimer = timer
            DispatchQueue.main.asyncAfter(deadline: .now() + RemoteWidgetRenderer.contentSettle, execute: timer)
        }
        releaseSizes(upTo: sizes)
        viewportChanged()
        proxy.shown(frame: number)
        onFrame?(number)
    }

    fileprivate func received(state decoded: WidgetRenderState) {
        guard !destroyed else {
            return
        }
        let hadSelection = state.hasSelection
        state = decoded
        if decoded.hasSelection != hadSelection {
            onTextSelectionChange?(decoded.hasSelection)
        }
    }

    fileprivate func received(surfaces decoded: [WidgetRemoteSurface]) {
        guard !destroyed else {
            return
        }
        reportedSurfaces = WidgetRemoteSurface.bounded(decoded, within: host.bounds.size)
        place(reportedSurfaces)
    }

    private func place(_ surfaces: [WidgetRemoteSurface]) {
        let scale = backingScale
        hostedSurfaces = Platform.current.compositor.batch(animated: false) {
            placedSurfaces.place(surfaces, visible: { hostVisible && remoteView.windowVisible },
                make: { remoteView.attachHostedSurface($0) },
                remove: { remoteView.detachHostedSurface($0) },
                position: { remoteView.positionHostedSurface($0, frame: $1, scale: scale) },
                layout: { surfaceLayout?($0, $1, scale, $2) })
        }
    }

    private var menuOpen = false

    func received(menu: WidgetRemoteMenu, reply: @escaping (Int) -> Void) {
        guard !destroyed, !menuOpen, host.hostWindow != nil, trust.allowsMenu(now: ProcessInfo.processInfo.systemUptime),
              let (menu, anchor) = menu.presentation(within: host.bounds.size, flipped: host.isFlipped) else {
            return reply(-1)
        }
        menuOpen = true
        let finish: (Int?) -> Void = { [weak self] choice in
            self?.menuOpen = false
            reply(choice.flatMap { menu.accepts($0) ? $0 : nil } ?? -1)
        }
        guard let present = RemoteWidgetRenderer.presentMenu else {
            return finish(nil)
        }
        present(menu, anchor, host, finish)
    }

    func overloaded(_ reason: String) {
        received(death: reason)
        channel.close()
    }

    fileprivate func received(death reason: String) {
        guard deathReason == nil, !destroyed else {
            return
        }
        deathReason = reason
        channel.close()
        onDiag?("render-service", reason)
        onDied?(reason)
    }
}

private final class OpenOnce {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed {
            return false
        }
        claimed = true
        return true
    }
}

struct RendererInbound {
    private let text: String?
    let object: [String: Any]
    let encoded: [String: String]
    let type: String?
    let eventType: String?
    let trusted: Bool
    let qid: Int?

    static let encodedMembers = ["ev", "result", "entries"]

    init?(json: String) {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else {
            return nil
        }
        self.init(json: json, object: object)
    }

    var json: String {
        if let text = text {
            return text
        }
        guard JSONSerialization.isValidJSONObject(object), let data = try? JSONSerialization.data(withJSONObject: object) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }

    init(json: String?, object: [String: Any], encoded: [String: String]? = nil) {
        self.text = json
        self.object = object
        type = object["type"] as? String
        eventType = (object["ev"] as? [String: Any])?["type"] as? String
        trusted = object["trusted"] as? Bool == true
        qid = (object["qid"] as? NSNumber)?.intValue
        if let encoded = encoded {
            self.encoded = encoded
        } else {
            var made: [String: String] = [:]
            for key in RendererInbound.encodedMembers {
                if let value = object[key] {
                    made[key] = WidgetHost.encodedMember(value)
                }
            }
            self.encoded = made
        }
    }

    static func cost(of json: String) -> Int {
        var nodes = 0
        for byte in json.utf8 where byte == UInt8(ascii: "[") || byte == UInt8(ascii: "{") || byte == UInt8(ascii: ",") {
            nodes += 1
        }
        return json.utf8.count * 4 + nodes * 64
    }

    var isHostQueryAnswer: Bool {
        return type == "result" && (qid ?? 0) < 0
    }

    var untrusted: RendererInbound? {
        var object = self.object
        object["trusted"] = false
        return RendererInbound(json: nil, object: object, encoded: encoded)
    }
}

final class Receiver: WidgetRenderClientXPC {
    weak var owner: RemoteWidgetRenderer?
    weak var channel: IsolatedChannel?

    private var orphaned: Bool {
        guard owner == nil else {
            return false
        }
        channel?.close()
        return true
    }
    let budget = WidgetMainBudget()
    private let lock = NSLock()
    private var reportedOverload = false
    private var pendingFrame: (number: Int, slot: Int, width: Double, height: Double, top: Double, sizes: Int, generation: Int)?
    private var surfaceGeneration: [Int: Int] = [:]
    private var pendingSurfaces: Data?
    private var pendingDiags = 0
    static let maxPendingDiags = 32
    static let maxDiagsPerSecond = 50
    private var diagRate = WidgetInboundRate(maxMessages: Receiver.maxDiagsPerSecond)
    static let smallBlock = 256

    private func onMain(_ size: Int = Receiver.smallBlock, after delay: TimeInterval = 0, _ body: @escaping (RemoteWidgetRenderer) -> Void) {
        guard budget.take(size) else {
            overload()
            return
        }
        let block: () -> Void = { [weak self] in
            let started = MainTimeMeter.threadCPUTime()
            let owner = self?.owner
            if let owner = owner {
                body(owner)
            }
            self?.budget.give(size)
            if let meter = owner?.mainMeter {
                meter.record(MainTimeMeter.threadCPUTime() - started, now: ProcessInfo.processInfo.systemUptime)
            }
        }
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: block)
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }

    static let maxFrameRate: Double = 120
    private var pendingReset = false
    private var pendingSurfacesBySlot: [Int: (allocation: WidgetSurfaceAllocation, generation: Int)] = [:]
    private var visualScheduled = false
    private var lastVisual: CFTimeInterval = 0

    private func claimVisual() -> Bool {
        guard !visualScheduled else {
            return false
        }
        visualScheduled = true
        return true
    }

    private func scheduleVisual() {
        lock.lock()
        let last = lastVisual
        lock.unlock()
        let delay = max(0, last + 1 / Receiver.maxFrameRate - ProcessInfo.processInfo.systemUptime)
        onMain(after: delay) { [weak self] owner in
            guard let self = self else {
                return
            }
            self.lock.lock()
            let reset = self.pendingReset
            let surfaces = self.pendingSurfacesBySlot
            let frame = self.pendingFrame
            self.pendingReset = false
            self.pendingSurfacesBySlot.removeAll()
            self.pendingFrame = nil
            self.visualScheduled = false
            let now = ProcessInfo.processInfo.systemUptime
            let interval = 1 / Receiver.maxFrameRate
            self.lastVisual = max(self.lastVisual + interval, now - interval)
            self.lock.unlock()
            if reset {
                owner.receivedReset()
            }
            for (slot, pending) in surfaces.sorted(by: { $0.key < $1.key }) {
                owner.received(allocation: pending.allocation, slot: slot)
            }
            if let frame = frame, (surfaces[frame.slot]?.generation ?? frame.generation) <= frame.generation {
                owner.received(frame: frame.number, slot: frame.slot, width: frame.width, height: frame.height, top: frame.top, sizes: frame.sizes)
            }
        }
    }

    static let releaseQueue = DispatchQueue(label: "widget.render.release", qos: .utility)

    final class Payload {
        var message: RendererInbound?

        init(_ message: RendererInbound) {
            self.message = message
        }
    }

    private func overload() {
        lock.lock()
        let first = !reportedOverload
        reportedOverload = true
        lock.unlock()
        guard first else {
            return
        }
        DispatchQueue.main.async { [weak self] in
            self?.owner?.overloaded("the widget render service sent more than the app takes at once")
        }
    }

    private var rate = WidgetInboundRate()
    private let rateLock = NSLock()
    static let maxEventBytes = 64 << 10

    private func admitRate(_ size: Int) -> Bool {
        rateLock.lock()
        let allowed = rate.allows(size, now: ProcessInfo.processInfo.systemUptime)
        rateLock.unlock()
        if !allowed {
            budget.trip()
            overload()
        }
        return allowed
    }

    func receive(_ message: IsolatedChannel.Message) {
        guard !WidgetRenderChannel.receive(message, for: self) else { return }
        died("the widget render service sent an unreadable message")
    }

    func preparedMessage(_ payload: Data, sourceBytes: Int) {
        let limits = LoomAssetValuePayload.Limits.widgetRenderMessage
        guard !orphaned, !budget.isTripped, (1...limits.inputBytes).contains(sourceBytes),
              payload.count <= limits.replyBytes, admitRate(max(sourceBytes, payload.count)),
              max(sourceBytes, payload.count) * 4 <= WidgetMainBudget.maxBytes,
              let value = try? LoomAssetValuePayload.decode(payload, limits: limits) else { return }
        var nodes = 0
        let minimumSourceBytes = Receiver.minimumSourceBytes(value, nodes: &nodes)
        let cost = max(sourceBytes, payload.count) * 4 + nodes * 64
        guard sourceBytes >= minimumSourceBytes, cost <= WidgetMainBudget.maxBytes,
              let object = value.foundationObject as? [String: Any] else { return }
        enqueue(RendererInbound(json: nil, object: object), size: sourceBytes, cost: cost)
    }

    static func minimumSourceBytes(_ value: LoomAssetValue, nodes: inout Int) -> Int {
        nodes += 1
        switch value {
        case .null, .bool(true): return 4
        case .bool(false): return 5
        case .int, .double: return 1
        case let .string(text): return text.utf8.count + 2
        case let .list(items):
            return items.reduce(max(2, items.count + 1)) { $0 + minimumSourceBytes($1, nodes: &nodes) }
        case let .record(fields):
            return fields.reduce(max(2, fields.count + 1)) { $0 + $1.key.utf8.count + 3 + minimumSourceBytes($1.value, nodes: &nodes) }
        }
    }

    func message(_ json: String) {
        guard !orphaned else {
            return
        }
        let size = json.utf8.count
        guard size <= WidgetRenderXPCInterface.maxMessageBytes, !budget.isTripped, admitRate(size) else {
            return
        }
        let cost = RendererInbound.cost(of: json)
        guard cost <= WidgetMainBudget.maxBytes, let message = RendererInbound(json: json) else {
            return
        }
        enqueue(message, size: size, cost: cost)
    }

    private func enqueue(_ message: RendererInbound, size: Int, cost: Int) {
        switch message.type {
        case "event" where message.eventType == "input":
            guard size <= RemoteWidgetRenderer.maxPlainMessageBytes else {
                return
            }
        case "event", "resize", "gesture", "size":
            guard size <= Receiver.maxEventBytes else {
                return
            }
        case "result":
            break
        default:
            guard size <= RemoteWidgetRenderer.maxPlainMessageBytes else {
                return
            }
        }
        let payload = Payload(message)
        onMain(cost) { owner in
            if let message = payload.message {
                owner.received(message: message)
            }
            Receiver.releaseQueue.async {
                payload.message = nil
            }
        }
    }

    func diag(_ kind: String, detail: String) {
        guard !orphaned else {
            return
        }
        lock.lock()
        let allowed = diagRate.allows(0, now: ProcessInfo.processInfo.systemUptime)
        guard allowed, pendingDiags < Receiver.maxPendingDiags else {
            lock.unlock()
            return
        }
        pendingDiags += 1
        lock.unlock()
        let kind = WidgetRenderLimits.boundedText(kind, bytes: 128)
        let detail = WidgetRenderLimits.boundedText(detail, bytes: 4096)
        onMain(Receiver.smallBlock + kind.utf8.count + detail.utf8.count) { [weak self] owner in
            self?.lock.lock()
            self?.pendingDiags -= 1
            self?.lock.unlock()
            owner.received(diag: kind, detail: detail)
        }
    }

    func stop() {
        lock.lock()
        owner = nil
        pendingReset = false
        pendingSurfacesBySlot.removeAll()
        pendingFrame = nil
        pendingSurfaces = nil
        surfaceGeneration.removeAll()
        lock.unlock()
    }

    func reset() {
        guard !orphaned else {
            return
        }
        lock.lock()
        guard owner != nil else {
            lock.unlock()
            return
        }
        pendingReset = true
        pendingSurfacesBySlot.removeAll()
        pendingFrame = nil
        let schedule = claimVisual()
        lock.unlock()
        if schedule {
            scheduleVisual()
        }
    }

    func surface(_ slot: Int, surface: PlatformWidgetFrameSurface) {
        guard WidgetRenderLimits.accepts(slot: slot), !orphaned else {
            return
        }
        guard let allocation = WidgetSurfaceAllocation(surface, received: true) else {
            overload()
            return
        }
        guard !orphaned else {
            return
        }
        lock.lock()
        guard owner != nil else {
            lock.unlock()
            return
        }
        let generation = (surfaceGeneration[slot] ?? 0) + 1
        surfaceGeneration[slot] = generation
        pendingSurfacesBySlot[slot] = (allocation, generation)
        let schedule = claimVisual()
        lock.unlock()
        if schedule {
            scheduleVisual()
        }
    }

    func frame(_ number: Int, slot: Int, width: Double, height: Double, top: Double, sizes: Int) {
        guard !orphaned else {
            return
        }
        lock.lock()
        guard owner != nil else {
            lock.unlock()
            return
        }
        pendingFrame = (number, slot, width, height, top, sizes, surfaceGeneration[slot] ?? 0)
        let schedule = claimVisual()
        lock.unlock()
        if schedule {
            scheduleVisual()
        }
    }

    private let decodeQueue = DispatchQueue(label: "widget.render.decode", qos: .userInitiated)
    private var pendingState: Data?

    func state(_ data: Data) {
        guard !orphaned, !budget.isTripped, admitRate(data.count) else {
            return
        }
        guard data.count <= WidgetRenderXPCInterface.maxStateBytes else {
            return
        }
        lock.lock()
        let idle = pendingState == nil
        pendingState = data
        lock.unlock()
        guard idle else {
            return
        }
        decodeQueue.async { [weak self] in
            guard let self = self else {
                return
            }
            self.lock.lock()
            let latest = self.pendingState
            self.pendingState = nil
            self.lock.unlock()
            guard let latest = latest, let decoded = WidgetRenderXPCInterface.decodeReply(WidgetRenderState.self, from: latest)?.bounded else {
                return
            }
            self.onMain { $0.received(state: decoded) }
        }
    }

    func surfaces(_ data: Data) {
        guard !orphaned, !budget.isTripped, admitRate(data.count) else {
            return
        }
        guard data.count <= WidgetRenderXPCInterface.maxMessageBytes else {
            return
        }
        lock.lock()
        guard owner != nil else {
            lock.unlock()
            return
        }
        let idle = pendingSurfaces == nil
        pendingSurfaces = data
        lock.unlock()
        guard idle else {
            return
        }
        decodeQueue.async { [weak self] in
            guard let self = self else {
                return
            }
            self.lock.lock()
            let latest = self.pendingSurfaces
            self.pendingSurfaces = nil
            self.lock.unlock()
            guard let latest = latest, let decoded = WidgetRenderXPCInterface.decodeReply([WidgetRemoteSurface].self, from: latest) else {
                return
            }
            let bounded = Array(decoded.prefix(WidgetRenderXPCInterface.maxSurfaces))
            self.onMain { $0.received(surfaces: bounded) }
        }
    }

    func died(_ reason: String) {
        guard !orphaned else {
            return
        }
        onMain { $0.received(death: reason) }
    }

    static let maxMenuBytes = 256 << 10

    func menu(_ data: Data, reply: @escaping (Int) -> Void) {
        guard !orphaned else {
            return reply(-1)
        }
        guard data.count <= Receiver.maxMenuBytes, !budget.isTripped, admitRate(data.count), let menu = WidgetRenderXPCInterface.decodeReply(WidgetRemoteMenu.self, from: data) else {
            return reply(-1)
        }
        let cost = Receiver.smallBlock + data.count
        guard budget.take(cost) else {
            overload()
            return reply(-1)
        }
        DispatchQueue.main.async { [weak self] in
            defer { self?.budget.give(cost) }
            guard let owner = self?.owner else {
                return reply(-1)
            }
            if let meter = owner.mainMeter {
                meter.measure { owner.received(menu: menu, reply: reply) }
            } else {
                owner.received(menu: menu, reply: reply)
            }
        }
    }
}

@_spi(WidgetRenderXPC)
extension RemoteWidgetRenderer: MacLayerHosting {
    public var hostedLayers: MacHostedLayers { remoteView.macHostedLayers ?? fallbackHostedLayers }
}

extension RemoteWidgetRenderer: SurfaceHostingRenderer {}

extension RemoteWidgetRenderer {
    var host: PlatformHost { remoteView.host }
    public var view: WidgetSandbox.PlatformView { remoteView.host as! WidgetSandbox.PlatformView }

    public typealias MenuPresenter = (_ menu: WidgetRemoteMenu, _ anchor: CGRect, _ view: PlatformHost, _ completion: @escaping (Int?) -> Void) -> Void
    public static var presentMenu: MenuPresenter?

    public var textSelectionColor: PlatformColor {
        get { selectionColor }
        set {
            selectionColor = newValue
            let color = newValue.space == .sRGB ? newValue : newValue.convertedToSRGBUsingColorSync()
            guard let color, color.components.count >= 4 else { return }
            setSelectionColor([Double(color.components[0]), Double(color.components[1]), Double(color.components[2]), Double(color.components[3])])
        }
    }

    public func snapshot(completion: @escaping (WidgetSandbox.PlatformImage?) -> Void) {
        completion(snapshot())
    }

    public func snapshot() -> WidgetSandbox.PlatformImage? {
        snapshot { data, layout in
            Platform.current.compositor.makeBGRASnapshotImage(data: data, width: layout.width, height: layout.rows, bytesPerRow: layout.bytesPerRow, size: layout.size) as? WidgetSandbox.PlatformImage
        }
    }
}

private extension WidgetRemoteInput {
    init(_ input: PlatformRemoteWidgetInput) {
        let kind: Kind
        switch input.kind {
        case .down: kind = .down
        case .drag: kind = .drag
        case .up: kind = .up
        case .move: kind = .move
        case .exit: kind = .exit
        case .scroll: kind = .scroll
        }
        self.init(kind: kind, x: input.x, y: input.y, clickCount: input.clickCount, modifiers: input.modifiers,
                  deltaX: input.deltaX, deltaY: input.deltaY, precise: input.precise, phase: input.phase, momentumPhase: input.momentumPhase)
    }
}

private final class HeadlessRemoteWidgetView: PlatformRemoteWidgetView, PlatformHost, PlatformObservation {
    var frame: CGRect
    var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    var exposedBounds: CGRect { bounds }
    var isConcealed: Bool { false }
    var isFlipped: Bool { true }
    var hostWindow: PlatformWindow? { nil }
    var parentHost: PlatformHost? { nil }
    var subhosts: [PlatformHost] { [] }
    var isHidden = false
    var alphaValue: CGFloat = 1
    var host: PlatformHost { self }
    var windowVisible: Bool { false }
    var viewportThreshold: Double = 0
    var viewport: (top: Double, height: Double)? { nil }
    var onGeometryChanged: (() -> Void)?
    var onViewportChanged: (() -> Void)?
    var onVisibilityChanged: (() -> Void)?
    var onInput: ((PlatformRemoteWidgetInput) -> Void)?
    var onMenuClick: ((Double, Double, @escaping () -> Void) -> Void)?
    var shouldScroll: ((CGPoint) -> Bool)?

    init(width: CGFloat) {
        self.frame = CGRect(x: 0, y: 0, width: width, height: 300)
    }

    func isWithin(_ ancestor: PlatformHost) -> Bool { ancestor === self }
    func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint { point }
    func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint { point }
    func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect { rect }
    func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect { rect }
    func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?) {}
    func removeFromSuperview() {}
    func deliver(_ event: PlatformInputEvent) {}
    func host(at point: CGPoint) -> PlatformHost? { nil }
    func observeLayout(_ changed: @escaping () -> Void) -> PlatformObservation { self }
    func observeHostWindow(_ changed: @escaping (PlatformWindow?) -> Void) -> PlatformObservation { self }
    func cancel() {}
    func show(surface: AnyObject, scale: CGFloat, frame: CGRect) {}
    func clearContent() {}
    func attachHostedSurface(_ token: String) -> PlatformSurface? { nil }
    func positionHostedSurface(_ surface: PlatformSurface, frame: CGRect, scale: CGFloat) {}
    func detachHostedSurface(_ surface: PlatformSurface) {}
}
