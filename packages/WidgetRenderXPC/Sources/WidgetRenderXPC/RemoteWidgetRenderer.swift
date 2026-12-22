import PlatformServices
import BoundedMemory
import LoomAssetWire
import AppKit
import QuartzCore
import IOSurface
import WidgetSandbox
import WidgetSandboxProtocol

public final class RemoteWidgetRenderer: NSObject, Renderer, TaskRenderer, SurfaceHostingRenderer, ParsedMessageRenderer, MainTimedRenderer {
    public static var serviceName: String? = WidgetRenderXPCInterface.embeddedServiceName()
    public static var endpoint: NSXPCListenerEndpoint?

    public static var isAvailable: Bool {
        return endpoint != nil || serviceName != nil
    }

    private static var warmConnection: NSXPCConnection?
    static var hasWarmConnection: Bool { warmConnection != nil }
    static var testWarmConnection: NSXPCConnection? { warmConnection }

    public static func dropWarmConnection() {
        precondition(Thread.isMainThread)
        let connection = warmConnection
        warmConnection = nil
        connection?.invalidate()
    }

    public static func prewarm(width: CGFloat) {
        precondition(Thread.isMainThread)
        guard warmConnection == nil else {
            return
        }
        let connection: NSXPCConnection
        if let endpoint = endpoint {
            connection = NSXPCConnection(listenerEndpoint: endpoint)
        } else if let serviceName = serviceName {
            connection = NSXPCConnection(serviceName: serviceName)
        } else {
            return
        }
        connection.remoteObjectInterface = WidgetRenderXPCInterface.service()
        connection.exportedInterface = WidgetRenderXPCInterface.client()
        let receiver = Receiver()
        receiver.connection = connection
        connection.exportedObject = receiver
        connection.interruptionHandler = { [weak connection] in
            DispatchQueue.main.async {
                guard let connection else { return }
                if warmConnection === connection {
                    warmConnection = nil
                }
                connection.invalidate()
            }
        }
        connection.invalidationHandler = { [weak connection] in
            DispatchQueue.main.async {
                guard let connection else { return }
                if warmConnection === connection {
                    warmConnection = nil
                }
            }
        }
        connection.resume()
        warmConnection = connection
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in } as? WidgetRenderServiceXPC
        proxy?.prewarm(width: Double(width), scale: Double(Platform.current.screens.main?.backingScaleFactor ?? 2))
    }

    public var onMessage: ((String) -> Void)?
    public var onParsedMessage: ((_ message: [String: Any], _ encoded: [String: String]) -> Void)?
    public var onDiag: ((String, String) -> Void)?
    public var onTextSelectionChange: ((Bool) -> Void)?
    public var onFrame: ((Int) -> Void)?
    public var onDied: ((String) -> Void)?

    private let remoteView: RemoteWidgetView
    private let connection: NSXPCConnection
    let receiver: Receiver
    private var proxy: WidgetRenderServiceXPC?
    private var settings: WidgetRenderSettings
    private var hostVisible = true
    private var sentVisible: Bool?
    private var sentGeometry: (width: Double, height: Double, scale: Double)?
    private var surfaces: [Int: WidgetSurfaceAllocation] = [:]
    private var clientFrames = WidgetClientFrames()
    private var shownAllocation: WidgetSurfaceAllocation?
    var shownSurface: IOSurface? { shownAllocation?.surface }
    private var shownSize = CGSize.zero
    private(set) var shownScale: CGFloat = 1
    private(set) var shownTop: CGFloat = 0
    private var shownHeight: CGFloat = 0
    private var sentViewport: (top: Double, height: Double)?
    static let viewportStep: Double = 32
    private var destroyed = false
    public private(set) var state = WidgetRenderState()
    public private(set) var framesShown = 0
    public private(set) var surfacesReceived = 0
    public private(set) var surfaceResets = 0
    var heldSurfaces: Int {
        return surfaces.count
    }
    public private(set) var deathReason: String?
    private var placedSurfaces: [String: CALayer] = [:]
    private var reportedSurfaces: [WidgetRemoteSurface] = []
    private(set) var hostedSurfaces: [WidgetRemoteSurface] = []

    public var surfaceLayer: ((String) -> CALayer?)? {
        didSet {
            guard !destroyed else {
                return
            }
            updateSettings { $0.hostsSurfaces = surfaceLayer != nil }
            if surfaceLayer == nil {
                place([])
            }
        }
    }

    public var surfaceLayout: ((String, CGSize, CGFloat, Bool) -> Void)?

    public var view: NSView {
        return remoteView
    }

    public convenience init?(theme: String, width: CGFloat, selectsTextByDefault: Bool = false) {
        if let endpoint = RemoteWidgetRenderer.endpoint {
            self.init(connection: NSXPCConnection(listenerEndpoint: endpoint), theme: theme, width: width, selectsTextByDefault: selectsTextByDefault)
        } else if let serviceName = RemoteWidgetRenderer.serviceName {
            self.init(connection: NSXPCConnection(serviceName: serviceName), theme: theme, width: width, selectsTextByDefault: selectsTextByDefault)
        } else {
            return nil
        }
    }

    init(connection: NSXPCConnection, theme: String, width: CGFloat, selectsTextByDefault: Bool) {
        precondition(Thread.isMainThread)
        self.connection = connection
        self.settings = WidgetRenderSettings(selectsTextByDefault: selectsTextByDefault)
        self.remoteView = RemoteWidgetView(frame: NSRect(x: 0, y: 0, width: width, height: 300))
        self.receiver = Receiver()
        let meter = MainTimeMeter(label: "render")
        self.mainMeter = meter
        super.init()
        receiver.owner = self
        meter.onTrip = { [weak self] in
            self?.overloaded("the widget render service took too much of the main thread")
        }
        remoteView.owner = self
        connection.remoteObjectInterface = WidgetRenderXPCInterface.service()
        connection.exportedInterface = WidgetRenderXPCInterface.client()
        connection.exportedObject = receiver
        let receiver = self.receiver
        connection.interruptionHandler = {
            receiver.died("the widget render service stopped")
        }
        connection.invalidationHandler = {
            receiver.died("the widget render service connection closed")
        }
        connection.resume()
        proxy = connection.remoteObjectProxyWithErrorHandler { error in
            receiver.died(error.localizedDescription)
        } as? WidgetRenderServiceXPC
        let scale = Double(Platform.current.screens.main?.backingScaleFactor ?? 2)
        let opened = OpenOnce()
        let openTimeoutWork = DispatchWorkItem {
            if opened.claim() {
                receiver.died("the widget render service did not answer")
            }
        }
        self.openTimeoutWork = openTimeoutWork
        proxy?.open(theme: theme, width: Double(width), scale: scale, settings: WidgetRenderXPCInterface.encode(settings)) { error in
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
        connection.invalidate()
    }

    public func load() {
        proxy?.load()
    }

    private let outbound = DispatchQueue(label: "widget.render.outbound", qos: .userInitiated)

    public func send(_ json: String) {
        guard !destroyed, let proxy = proxy else {
            return
        }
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
        proxy?.setTheme(theme)
    }

    public func evaluate(_ script: String, completion: @escaping (String?) -> Void) {
        completion(nil)
    }

    public func snapshot(completion: @escaping (NSImage?) -> Void) {
        completion(snapshot())
    }

    static let maxSnapshotPixels = 4 << 20

    public func snapshot() -> NSImage? {
        guard let meter = mainMeter, Thread.isMainThread else {
            return copySnapshot()
        }
        var image: NSImage?
        meter.measure { image = copySnapshot() }
        return image
    }

    private func copySnapshot() -> NSImage? {
        guard let allocation = shownAllocation, shownSize.width > 0, shownSize.height > 0, shownTop == 0, shownSize.height + 1 >= shownHeight,
              let requestedRows = Int(exactly: (shownSize.height * shownScale).rounded(.up)) else { return nil }
        let rows = min(allocation.height, max(1, requestedRows))
        guard allocation.width <= RemoteWidgetRenderer.maxSnapshotPixels / rows,
              allocation.bytesPerRow <= RemoteWidgetRenderer.maxSnapshotPixels * 4 / rows else { return nil }
        let surface = allocation.surface
        guard surface.lock(options: .readOnly, seed: nil) == KERN_SUCCESS else { return nil }
        let copied = SurfaceBytes.copy(surface, offset: 0, count: allocation.bytesPerRow * rows)
        surface.unlock(options: .readOnly, seed: nil)
        guard let pixels = copied, let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: allocation.width, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: allocation.bytesPerRow, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)], provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return NSImage(cgImage: image, size: shownSize)
    }

    public func destroy() {
        guard !destroyed else {
            return
        }
        destroyed = true
        openTimeoutWork?.cancel()
        openTimeoutWork = nil
        proxy?.destroy()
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
        heldSizes.removeAll()
        heldHostAnswers.removeAll()
        surfaces.removeAll()
        clientFrames.resetSlots()
        shownAllocation = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        remoteView.content.contents = nil
        CATransaction.commit()
        receiver.stop()
        contentTimer?.cancel()
        contentTimer = nil
        connection.invalidate()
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
        proxy?.update(settings: WidgetRenderXPCInterface.encode(next))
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
        proxy?.setVisible(visible)
    }

    func geometryChanged() {
        let rate = RemoteWidgetRenderer.frameRate(of: remoteView.window.flatMap { Platform.current.screens.screen(for: $0.frame) } ?? Platform.current.screens.main)
        if rate != settings.frameRate {
            updateSettings { $0.frameRate = rate }
        }
        let size = remoteView.bounds.size
        let scale = Double(remoteView.window?.backingScaleFactor ?? Platform.current.screens.main?.backingScaleFactor ?? 2)
        guard size.width > 0, size.height > 0 else {
            return
        }
        let geometry = (width: Double(size.width), height: Double(size.height), scale: scale)
        if let sent = sentGeometry, sent == geometry {
            viewportChanged()
            return
        }
        sentGeometry = geometry
        proxy?.setSize(width: geometry.width, height: geometry.height, scale: geometry.scale)
        viewportChanged()
    }

    func viewportChanged() {
        guard !destroyed, Double(remoteView.bounds.height) > WidgetRenderXPCInterface.windowThreshold, let area = remoteView.viewportArea, area.height > 0, area.intersects(remoteView.bounds) else {
            return
        }
        let viewport = (top: Double(area.minY), height: Double(area.height))
        if let sent = sentViewport, abs(sent.top - viewport.top) < RemoteWidgetRenderer.viewportStep, abs(sent.height - viewport.height) < 1 {
            return
        }
        sentViewport = viewport
        proxy?.setViewport(top: viewport.top, height: viewport.height)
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
        let now = CACurrentMediaTime()
        lastInput = now
        switch input.kind {
        case .down:
            lastPress = now
            press = Press(time: now)
        case .drag, .up:
            lastPress = now
            press?.time = now
        case .move, .exit, .scroll:
            break
        }
        if let encoded = WidgetRenderWire.encodeInput(input) {
            proxy?.input(encoded)
        }
    }

    func scrolls(at point: CGPoint) -> Bool {
        return containsHorizontalScrollRegion(at: point) || containsVerticalScrollRegion(at: point)
    }

    public func containsHorizontalScrollRegion(at point: CGPoint) -> Bool {
        return state.horizontalScrollRegions.contains { $0.contains(point) }
    }

    public func containsVerticalScrollRegion(at point: CGPoint) -> Bool {
        return state.verticalScrollRegions.contains { $0.contains(point) }
    }

    public var selectedText: String? {
        return state.selectedText
    }

    public func clearTextSelection() {
        ask(WidgetRemoteAsk(call: .clearSelection)) { _ in }
    }

    public var textSelectionColor: NSColor = NSColor.selectedTextBackgroundColor {
        didSet {
            guard let color = textSelectionColor.usingColorSpace(.sRGB) else {
                return
            }
            let rgba = [Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent), Double(color.alphaComponent)]
            updateSettings { $0.selectionColor = rgba }
        }
    }

    public func ask(_ request: WidgetRemoteAsk, timeout: TimeInterval = 5, completion: @escaping (WidgetRemoteAnswer) -> Void) {
        guard !destroyed, let proxy = proxy else {
            return completion(WidgetRemoteAnswer(ok: false))
        }
        switch request.call {
        case .agentClick:
            lastInput = CACurrentMediaTime()
            lastPress = lastInput
            press = Press(time: lastInput)
        case .agentPress:
            lastInput = CACurrentMediaTime()
            lastPress = lastInput
        case .menuClick:
            menuGrant = CACurrentMediaTime()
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

    private var heldSizes: [(index: Int, message: RendererInbound)] = []
    private var heldHostAnswers: [RendererInbound] = []
    private var contentReady = false
    private var contentTimer: DispatchWorkItem?
    static let contentSettle: TimeInterval = 0.25
    private var sizesReceived = 0
    private var lastInput: CFTimeInterval = -.infinity
    private var lastPress: CFTimeInterval = -.infinity
    private var press: Press?
    private var menuGrant: CFTimeInterval = -.infinity
    static let maxPlainMessageBytes = 1 << 20

    struct Press {
        var time: CFTimeInterval
        var position = -1
        var gestured = false
    }

    static let activationOrder = ["pointerdown", "mousedown", "pointerup", "mouseup", "click", "dblclick"]

    func revokeMenuGrant() {
        menuGrant = -.infinity
    }
    static let trustWindow: CFTimeInterval = 1
    static let maxHeldSizes = 64
    private var heldRelease: DispatchWorkItem?
    static let sizeHoldLimit: TimeInterval = 0.1

    fileprivate func received(message: RendererInbound) {
        guard !destroyed else {
            return
        }
        guard let message = admit(message, now: CACurrentMediaTime()) else {
            onDiag?("render-service", "dropped an input event no press of the app's asked for")
            return
        }
        if message.type == "size" {
            sizesReceived += 1
            heldSizes.append((sizesReceived, message))
            if heldSizes.count > RemoteWidgetRenderer.maxHeldSizes {
                heldSizes.removeFirst(heldSizes.count - RemoteWidgetRenderer.maxHeldSizes)
            }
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
        if !heldSizes.isEmpty, message.isHostQueryAnswer {
            heldHostAnswers.append(message)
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
        return admit(message, now: CACurrentMediaTime())?.json
    }

    func admit(_ message: RendererInbound, now: CFTimeInterval) -> RendererInbound? {
        let pressed = press.map { now - $0.time <= RemoteWidgetRenderer.trustWindow } ?? false
        if message.type == "gesture" {
            guard pressed, var current = press, !current.gestured, current.position < 0 else {
                return nil
            }
            current.gestured = true
            press = current
            return message
        }
        guard message.type == "event" else {
            return message
        }
        if let type = message.eventType, let position = RemoteWidgetRenderer.activationOrder.firstIndex(of: type) {
            let clickPosition = RemoteWidgetRenderer.activationOrder.firstIndex(of: "click") ?? 4
            let followsClick = type != "dblclick" || press?.position == clickPosition
            if pressed, message.trusted, followsClick, var current = press, position > current.position {
                current.position = position
                press = current
                return message
            }
            if type == "pointerdown" {
                return nil
            }
            return message.trusted ? message.untrusted : message
        }
        if message.eventType == "contextmenu" {
            guard now - menuGrant <= RemoteWidgetRenderer.trustWindow else {
                return nil
            }
            menuGrant = -.infinity
            return message
        }
        guard message.trusted else {
            return message
        }
        if now - lastPress <= RemoteWidgetRenderer.trustWindow {
            return message
        }
        guard now - lastInput <= RemoteWidgetRenderer.trustWindow else {
            return nil
        }
        return message.untrusted
    }

    private func releaseSizes(upTo index: Int = .max) {
        let ready = heldSizes.filter { $0.index <= index }
        heldSizes.removeAll { $0.index <= index }
        if heldSizes.isEmpty {
            heldRelease?.cancel()
            heldRelease = nil
        }
        for entry in ready where !destroyed {
            deliver(entry.message)
        }
        guard heldSizes.isEmpty, !heldHostAnswers.isEmpty else {
            return
        }
        let answers = heldHostAnswers
        heldHostAnswers.removeAll()
        for answer in answers where !destroyed {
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
        let surface = allocation.surface
        shownAllocation = allocation
        shownTop = geometry.top
        shownHeight = geometry.height
        shownSize = geometry.shownSize
        shownScale = geometry.scale
        remoteView.show(surface, size: geometry.surfaceSize, top: geometry.top, scale: geometry.scale)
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
        proxy?.shown(frame: number)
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
        reportedSurfaces = WidgetRemoteSurface.bounded(decoded, within: remoteView.bounds.size)
        place(reportedSurfaces)
    }

    private func place(_ surfaces: [WidgetRemoteSurface]) {
        let scale = remoteView.window?.backingScaleFactor ?? Platform.current.screens.main?.backingScaleFactor ?? 2
        let wanted = Set(surfaces.map { $0.token })
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (token, layer) in placedSurfaces where !wanted.contains(token) {
            layer.removeFromSuperlayer()
            placedSurfaces[token] = nil
            surfaceLayout?(token, .zero, scale, false)
        }
        var shown: [WidgetRemoteSurface] = []
        for surface in surfaces {
            var layer = placedSurfaces[surface.token]
            if layer == nil, let made = surfaceLayer?(surface.token) {
                made.zPosition = 0
                remoteView.surfaces.addSublayer(made)
                placedSurfaces[surface.token] = made
                layer = made
            }
            guard let placed = layer else {
                continue
            }
            if placed.frame != surface.rect {
                placed.frame = surface.rect
            }
            placed.contentsScale = scale
            surfaceLayout?(surface.token, surface.rect.size, scale, surface.active && hostVisible && remoteView.windowVisible)
            shown.append(surface)
        }
        CATransaction.commit()
        hostedSurfaces = shown
    }

    public typealias MenuPresenter = (_ menu: WidgetRemoteMenu, _ anchor: CGRect, _ view: NSView, _ completion: @escaping (Int?) -> Void) -> Void
    public static var presentMenu: MenuPresenter?
    private var menuOpen = false

    func received(menu: WidgetRemoteMenu, reply: @escaping (Int) -> Void) {
        guard !destroyed, !menuOpen, remoteView.window != nil, CACurrentMediaTime() - lastPress <= RemoteWidgetRenderer.trustWindow, let menu = menu.bounded(within: remoteView.bounds.size) else {
            return reply(-1)
        }
        let anchor: CGRect
        if remoteView.isFlipped {
            anchor = CGRect(x: menu.x, y: menu.top, width: menu.width, height: menu.height)
        } else {
            anchor = CGRect(x: menu.x, y: Double(remoteView.bounds.height) - menu.top - menu.height, width: menu.width, height: menu.height)
        }
        menuOpen = true
        let finish: (Int?) -> Void = { [weak self] choice in
            self?.menuOpen = false
            reply(choice.flatMap { menu.accepts($0) ? $0 : nil } ?? -1)
        }
        if let present = RemoteWidgetRenderer.presentMenu {
            present(menu, anchor, remoteView, finish)
        } else {
            RemoteWidgetMenu.present(menu, anchor: anchor, view: remoteView, completion: finish)
        }
    }

    func overloaded(_ reason: String) {
        received(death: reason)
        connection.invalidate()
    }

    fileprivate func received(death reason: String) {
        guard deathReason == nil, !destroyed else {
            return
        }
        deathReason = reason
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

final class InboundRate {
    static let maxMessagesPerSecond = 2000
    static let maxBytesPerSecond = 32 << 20
    private var windowStart: CFTimeInterval = 0
    private var messages = 0
    private var bytes = 0

    func allows(_ size: Int, now: CFTimeInterval) -> Bool {
        if now - windowStart >= 1 {
            windowStart = now
            messages = 0
            bytes = 0
        }
        messages += 1
        bytes += size
        return messages <= InboundRate.maxMessagesPerSecond && bytes <= InboundRate.maxBytesPerSecond
    }
}

final class MainBudget {
    static let maxBlocks = 1024
    static let maxBytes = 64 << 20
    private let lock = NSLock()
    private var blocks = 0
    private var bytes = 0
    private var tripped = false

    func trip() {
        lock.lock()
        tripped = true
        lock.unlock()
    }

    func take(_ size: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !tripped else {
            return false
        }
        guard blocks + 1 <= MainBudget.maxBlocks, bytes + size <= MainBudget.maxBytes else {
            tripped = true
            return false
        }
        blocks += 1
        bytes += size
        return true
    }

    func give(_ size: Int) {
        lock.lock()
        blocks -= 1
        bytes -= size
        lock.unlock()
    }

    var isTripped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return tripped
    }

    var pending: (blocks: Int, bytes: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (blocks, bytes)
    }
}

final class Receiver: NSObject, WidgetRenderClientXPC {
    weak var owner: RemoteWidgetRenderer?
    weak var connection: NSXPCConnection?

    private var orphaned: Bool {
        guard owner == nil else {
            return false
        }
        connection?.invalidate()
        return true
    }
    let budget = MainBudget()
    private let lock = NSLock()
    private var reportedOverload = false
    private var pendingFrame: (number: Int, slot: Int, width: Double, height: Double, top: Double, sizes: Int, generation: Int)?
    private var surfaceGeneration: [Int: Int] = [:]
    private var pendingSurfaces: Data?
    private var pendingDiags = 0
    static let maxPendingDiags = 32
    static let maxDiagsPerSecond = 50
    private var diagWindowStart: CFTimeInterval = 0
    private var diagsInWindow = 0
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
                meter.record(MainTimeMeter.threadCPUTime() - started, now: CACurrentMediaTime())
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
        let delay = max(0, last + 1 / Receiver.maxFrameRate - CACurrentMediaTime())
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
            let now = CACurrentMediaTime()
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

    private let rate = InboundRate()
    private let rateLock = NSLock()
    static let maxEventBytes = 64 << 10

    private func admitRate(_ size: Int) -> Bool {
        rateLock.lock()
        let allowed = rate.allows(size, now: CACurrentMediaTime())
        rateLock.unlock()
        if !allowed {
            budget.trip()
            overload()
        }
        return allowed
    }

    func preparedMessage(_ payload: Data, sourceBytes: Int) {
        let limits = LoomAssetValuePayload.Limits.widgetRenderMessage
        guard !orphaned, !budget.isTripped, (1...limits.inputBytes).contains(sourceBytes),
              payload.count <= limits.replyBytes, admitRate(max(sourceBytes, payload.count)),
              max(sourceBytes, payload.count) * 4 <= MainBudget.maxBytes,
              let value = try? LoomAssetValuePayload.decode(payload, limits: limits) else { return }
        var nodes = 0
        let minimumSourceBytes = Receiver.minimumSourceBytes(value, nodes: &nodes)
        let cost = max(sourceBytes, payload.count) * 4 + nodes * 64
        guard sourceBytes >= minimumSourceBytes, cost <= MainBudget.maxBytes,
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
        guard cost <= MainBudget.maxBytes, let message = RendererInbound(json: json) else {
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

    private static func boundedDiagnostic(_ text: String, bytes: Int) -> String {
        guard text.utf8.count > bytes else { return text }
        var end = text.utf8.index(text.utf8.startIndex, offsetBy: bytes)
        while end.samePosition(in: text.unicodeScalars) == nil {
            text.utf8.formIndex(before: &end)
        }
        return String(text[..<end])
    }

    func diag(_ kind: String, detail: String) {
        guard !orphaned else {
            return
        }
        lock.lock()
        let now = CACurrentMediaTime()
        if now - diagWindowStart >= 1 {
            diagWindowStart = now
            diagsInWindow = 0
        }
        diagsInWindow += 1
        guard pendingDiags < Receiver.maxPendingDiags, diagsInWindow <= Receiver.maxDiagsPerSecond else {
            lock.unlock()
            return
        }
        pendingDiags += 1
        lock.unlock()
        let kind = Receiver.boundedDiagnostic(kind, bytes: 128)
        let detail = Receiver.boundedDiagnostic(detail, bytes: 4096)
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

    func surface(_ slot: Int, surface: IOSurface) {
        guard WidgetRenderLimits.accepts(slot: slot), !orphaned else {
            return
        }
        guard let allocation = WidgetSurfaceAllocation(surface) else {
            overload()
            return
        }
        WidgetSurfaceColor.adopt(surface)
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

private final class RemoteWidgetMenu: NSObject {
    private var chosen: Int?

    static func present(_ remote: WidgetRemoteMenu, anchor: CGRect, view: NSView, completion: @escaping (Int?) -> Void) {
        let target = RemoteWidgetMenu()
        let menu = NSMenu()
        menu.autoenablesItems = false
        var selected: NSMenuItem?
        for (index, item) in remote.items.enumerated() {
            switch item.kind {
            case .separator:
                menu.addItem(.separator())
            case .header:
                let header = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
                header.isEnabled = false
                menu.addItem(header)
            case .option:
                let entry = NSMenuItem(title: item.title, action: #selector(RemoteWidgetMenu.choose(_:)), keyEquivalent: "")
                entry.target = target
                entry.tag = index
                entry.isEnabled = item.enabled
                entry.state = item.selected ? .on : .off
                menu.addItem(entry)
                if item.selected {
                    selected = entry
                }
            }
        }
        menu.minimumWidth = anchor.width
        let location = view.isFlipped ? CGPoint(x: anchor.minX, y: anchor.minY) : CGPoint(x: anchor.minX, y: anchor.maxY)
        menu.popUp(positioning: selected, at: location, in: view)
        completion(target.chosen)
    }

    @objc private func choose(_ sender: NSMenuItem) {
        chosen = sender.tag
    }
}
