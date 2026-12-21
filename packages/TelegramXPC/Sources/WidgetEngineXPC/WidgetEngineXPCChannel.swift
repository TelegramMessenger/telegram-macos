import LoomAssetWire
import LoomWireBytes
import Foundation
import WidgetSandbox
import WidgetSandboxProtocol

final class WidgetEngineXPCChannel: SandboxRemoteChannel {
    private let connection: NSXPCConnection
    private let receiver: Receiver
    private let features: Set<String>
    private let backend: QuickJSBackend
    private var proxy: WidgetEngineServiceXPC?
    fileprivate var initialHTML: String?
    private let priority: WidgetEnginePriority
    private let recovery: WidgetEngineRecoverySession
    private let shared: WidgetEngineRecovery

    convenience init(serviceName: String, features: Set<String>, backend: QuickJSBackend = .default) {
        self.init(connection: NSXPCConnection(serviceName: serviceName), scope: serviceName, features: features, backend: backend)
    }

    convenience init(endpoint: NSXPCListenerEndpoint, features: Set<String>, backend: QuickJSBackend = .default) {
        self.init(endpoint: endpoint, features: features, backend: backend, recovery: .shared)
    }

    convenience init(endpoint: NSXPCListenerEndpoint, features: Set<String>, backend: QuickJSBackend, recovery: WidgetEngineRecovery) {
        self.init(connection: NSXPCConnection(listenerEndpoint: endpoint), scope: recovery.scope(for: endpoint), features: features, backend: backend, recovery: recovery)
    }

    private init(connection: NSXPCConnection, scope: String, features: Set<String>, backend: QuickJSBackend, recovery shared: WidgetEngineRecovery = .shared) {
        self.features = features
        self.backend = backend
        self.shared = shared
        let recovery = WidgetEngineRecoverySession(scope: "\(scope)|\(backend.rawValue)", recovery: shared)
        self.recovery = recovery
        self.receiver = Receiver(recovery: recovery)
        self.connection = connection
        connection.remoteObjectInterface = WidgetEngineXPCInterface.service()
        let priorityProxy = connection.remoteObjectProxyWithErrorHandler { _ in } as? WidgetEngineServiceXPC
        self.priority = WidgetEnginePriority { change in
            switch change {
            case .hold: priorityProxy?.holdPriority {}
            case .release: priorityProxy?.releasePriority()
            }
        }
        connection.exportedInterface = WidgetEngineXPCInterface.client()
        connection.exportedObject = receiver
        let receiver = self.receiver
        connection.interruptionHandler = { [weak connection] in
            receiver.disconnected()
            connection?.invalidate()
        }
        connection.invalidationHandler = {
            receiver.disconnected()
        }
        connection.resume()
        proxy = connection.remoteObjectProxyWithErrorHandler { _ in
            receiver.disconnected()
        } as? WidgetEngineServiceXPC
    }

    private let closeOnce = Once()
    private var closing = false
    var openTimeout: TimeInterval = WidgetEngineXPCInterface.openTimeout
    var requestTimeout: TimeInterval = 5
    var closeTimeout: TimeInterval = WidgetEngineXPCInterface.closeTimeout
    private let wakeupLock = NSLock()
    private var wakeups = 0
    var timeoutWakeups: Int {
        wakeupLock.lock()
        defer { wakeupLock.unlock() }
        return wakeups
    }
    private func recordTimeoutWakeup() {
        wakeupLock.lock()
        wakeups += 1
        wakeupLock.unlock()
    }

    deinit {
        if !closing { connection.invalidate() }
    }

    func attach(_ sink: SandboxRemoteSink) {
        guard receiver.attach(sink) else { return }
        guard shared.allowsConnection else {
            receiver.disconnected(reason: "the widget engine restart budget was exceeded")
            connection.invalidate()
            return
        }
        let receiver = self.receiver
        let recovery = self.recovery
        let opened = Once()
        proxy?.open(features: WidgetEngineXPCInterface.encode(features: features), backend: backend.rawValue) { [weak connection] error in
            guard opened.claim() else { return }
            if let error {
                receiver.disconnected(reason: error)
                connection?.invalidate()
            } else {
                recovery.opened(processIdentifier: connection?.processIdentifier ?? 0)
            }
        }
        let openWork = DispatchWorkItem { [weak self, weak connection] in
            self?.recordTimeoutWakeup()
            guard opened.claim() else { return }
            receiver.disconnected()
            connection?.invalidate()
        }
        opened.attachTimeout(openWork)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + openTimeout, execute: openWork)
    }

    func prewarm(features: Set<String>) { proxy?.prewarm() }
    func start(html: String, config: SandboxConfig) {
        let html = initialHTML ?? html
        initialHTML = nil
        guard recovery.start(html) else {
            receiver.disconnected(reason: "the widget content is quarantined")
            connection.invalidate()
            return
        }
        proxy?.start(html: html, config: SandboxConfigWire(config))
        priority.started(visible: config.visible)
    }

    func event(_ json: String) { proxy?.event(json) }
    func activationEvent(_ json: String, gesture: Int) { proxy?.activationEvent(json, gesture: gesture) }
    func frame(_ time: Double) { proxy?.frame(time) }
    func viewport(innerWidth: Double, innerHeight: Double, dpr: Double) { proxy?.viewport(width: innerWidth, height: innerHeight, dpr: dpr) }
    func resize(_ entriesJson: String) { proxy?.resize(entriesJson) }
    func theme(_ theme: String, params: [String: String]) { proxy?.theme(theme, params: params as NSDictionary) }
    func contentSafeArea(_ area: WidgetContentSafeArea) { proxy?.contentSafeArea(WidgetEngineXPCInterface.encode(doubles: SandboxRemoteCoding.values(safeArea: area))) }
    func setData(_ data: WidgetData) { proxy?.setData(chatData: data.chatData, publicData: data.publicData) }
    func setVisible(_ visible: Bool) {
        proxy?.setVisible(visible)
        priority.visible(visible)
    }

    func pressBegan() { proxy?.press(began: true) }
    func pressEnded() { proxy?.press(began: false) }
    func stop(reason: String) {
        if reason == "the widget engine callback budget was exceeded" { recovery.failed(attributed: true) }
        proxy?.stop(reason)
        priority.stopped()
    }

    func answer(request id: Int, outcome: SandboxRemoteOutcome) {
        let wire = SandboxRemoteCoding.wire(outcome: outcome)
        proxy?.answer(request: id, answered: wire.answered, result: wire.result, failure: wire.failure)
    }
    func collectGarbage() { proxy?.collectGarbage() }

    func morph(html: String, completion: @escaping (Bool) -> Void) {
        guard recovery.start(html) else { return completion(false) }
        let once = Once()
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in
            if once.claim() { completion(false) }
        } as? WidgetEngineServiceXPC
        guard let proxy = proxy else {
            return completion(false)
        }
        let morphWork = DispatchWorkItem { [weak self, weak connection] in
            self?.recordTimeoutWakeup()
            guard once.claim() else { return }
            completion(false)
            connection?.invalidate()
        }
        once.attachTimeout(morphWork)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + requestTimeout, execute: morphWork)
        proxy.morph(html) { applied in
            if once.claim() { completion(applied) }
        }
    }

    func evaluateTrusted(_ code: String, completion: @escaping (String?) -> Void) {
        let once = Once()
        let proxy = connection.remoteObjectProxyWithErrorHandler { _ in
            if once.claim() { completion(nil) }
        } as? WidgetEngineServiceXPC
        guard let proxy = proxy else {
            return completion(nil)
        }
        let evaluateWork = DispatchWorkItem { [weak self, weak connection] in
            self?.recordTimeoutWakeup()
            guard once.claim() else { return }
            completion(nil)
            connection?.invalidate()
        }
        once.attachTimeout(evaluateWork)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + requestTimeout, execute: evaluateWork)
        proxy.evaluate(code) { [weak connection] value in
            guard once.claim() else { return }
            guard (value?.utf8.count ?? 0) <= 1 << 20 else {
                completion(nil)
                connection?.invalidate()
                return
            }
            completion(value)
        }
    }

    func close() {
        guard closeOnce.claim() else { return }
        priority.closed()
        guard let processIdentifier = recovery.closing() else {
            receiver.close()
            connection.invalidate()
            return
        }
        closing = true
        let connection = self.connection
        let recovery = self.recovery
        let receiver = self.receiver
        let settled = Once()
        let settle: (Bool) -> Void = { alive in
            guard settled.claim() else { return }
            receiver.forgetLoss()
            if alive { recovery.closed() } else { recovery.failed() }
            connection.invalidate()
        }
        receiver.close(onLoss: { settle(false) })
        guard let probe = connection.remoteObjectProxyWithErrorHandler({ _ in settle(false) }) as? WidgetEngineServiceXPC else {
            return settle(true)
        }
        let closeWork = DispatchWorkItem { [weak self] in
            self?.recordTimeoutWakeup()
            settle(true)
        }
        settled.attachTimeout(closeWork)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + closeTimeout, execute: closeWork)
        probe.ping { settle($0 == processIdentifier) }
    }

    private final class Once {
        private let lock = NSLock()
        private var done = false
        private var timeout: DispatchWorkItem?

        func attachTimeout(_ work: DispatchWorkItem) {
            lock.lock()
            let alreadyDone = done
            if !alreadyDone {
                timeout = work
            }
            lock.unlock()
            if alreadyDone {
                work.cancel()
            }
        }

        func claim() -> Bool {
            lock.lock()
            if done {
                lock.unlock()
                return false
            }
            done = true
            let work = timeout
            timeout = nil
            lock.unlock()
            work?.cancel()
            return true
        }
    }

    private final class Receiver: NSObject, WidgetEngineClientXPC {
        private let lock = NSLock()
        private weak var sink: SandboxRemoteSink?
        private var gone = false
        private var lost = false
        private var onLoss: (() -> Void)?
        private let recovery: WidgetEngineRecoverySession

        init(recovery: WidgetEngineRecoverySession) {
            self.recovery = recovery
        }

        func close(onLoss: (() -> Void)? = nil) {
            lock.lock()
            gone = true
            sink = nil
            let lostAlready = lost
            if !lostAlready { self.onLoss = onLoss }
            lock.unlock()
            if lostAlready { onLoss?() }
        }

        func forgetLoss() {
            lock.lock()
            onLoss = nil
            lock.unlock()
        }

        func attach(_ sink: SandboxRemoteSink) -> Bool {
            lock.lock()
            guard !gone else {
                lock.unlock()
                sink.remoteDisconnected()
                return false
            }
            self.sink = sink
            lock.unlock()
            return true
        }

        private var current: SandboxRemoteSink? {
            lock.lock()
            defer { lock.unlock() }
            return gone ? nil : sink
        }

        func disconnected(reason: String? = nil) {
            lock.lock()
            let sink = gone ? nil : self.sink
            let onLoss = reason == nil ? self.onLoss : nil
            if reason == nil {
                self.onLoss = nil
                lost = true
            }
            gone = true
            lock.unlock()
            onLoss?()
            guard let sink else { return }
            if reason == nil { recovery.failed() }
            if let reason {
                sink.remoteDied(reason.utf8.count <= 4096 ? reason : "invalid widget engine error")
            } else {
                sink.remoteDisconnected()
            }
        }

        func taskStarted() {
            guard let sink = current else { return }
            recovery.taskStarted()
            sink.remoteTaskStarted()
        }
        func taskCompleted() {
            guard let sink = current else { return }
            recovery.taskCompleted()
            sink.remoteTaskCompleted()
        }

        private func decode(on sink: SandboxRemoteSink, bytes: Int, _ body: @escaping () -> Void) {
            if let client = sink as? SandboxRemoteClient {
                client.remoteDecode(bytes: bytes, body)
            } else {
                body()
            }
        }

        func ops(_ json: String, canvas: Data?) {
            guard let sink = current else { return }
            guard json.utf8.count <= 32 << 20, (canvas?.count ?? 0) <= 32 << 20,
                  json.utf8.count + (canvas?.count ?? 0) <= 32 << 20 else { return disconnected(reason: "the widget callback payload was too large") }
            decode(on: sink, bytes: json.utf8.count + (canvas?.count ?? 0)) { [self] in
                guard let decoded = self.decodeCanvas(canvas) else { return sink.remoteDiag(kind: "protocol-violation", detail: "malformed canvas payload from the engine") }
                sink.remoteOps(json, canvas: decoded)
            }
        }

        func binaryOps(words: Data, strings: Data, canvas: Data?) {
            guard let sink = current else { return }
            guard words.count <= 32 << 20, strings.count <= 32 << 20, (canvas?.count ?? 0) <= 32 << 20,
                  words.count + strings.count + (canvas?.count ?? 0) <= 32 << 20 else { return disconnected(reason: "the widget callback payload was too large") }
            decode(on: sink, bytes: words.count + strings.count + (canvas?.count ?? 0)) { [self] in
                guard let payload = Self.decodeBinary(words: words, strings: strings), let decoded = self.decodeCanvas(canvas) else {
                    return sink.remoteDiag(kind: "protocol-violation", detail: "malformed binary ops from the engine")
                }
                sink.remoteBinaryOps(payload, canvas: decoded)
            }
        }

        private static func decodeBinary(words: Data, strings: Data) -> BinaryOpsPayload? {
            guard words.count % 4 == 0, words.count <= 32 << 20, strings.count <= 32 << 20 else { return nil }
            return BinaryOpsPayload(words: LoomWireBytes.signedWords32(words), strings: Array(strings))
        }

        private func decodeCanvas(_ data: Data?) -> [Int: WidgetCanvasBatch]? {
            guard let data = data, !data.isEmpty else {
                return [:]
            }
            return SandboxRemoteCoding.decodeCanvas(data)
        }

        func query(_ json: String, reply: @escaping (String, Data?) -> Void) {
            guard let sink = current else { return reply("{\"error\":\"dead\"}", nil) }
            let answer = sink.remoteQuery(json)
            reply(answer.json, answer.binary)
        }

        func listen(_ json: String) { current?.remoteListen(json) }
        func preventDefault(_ json: String) { current?.remotePreventDefault(json) }
        func anim(_ json: String) { current?.remoteAnim(json) }
        func requestsFrame() { current?.remoteRequestsFrame() }
        func log(_ level: String, text: String) { current?.remoteLog(level: level, text: text) }
        func diag(_ kind: String, detail: String) { current?.remoteDiag(kind: kind, detail: detail) }
        func bridge(_ method: String, args: Data) {
            guard let client = current as? SandboxRemoteClient, method.utf8.count <= 64 else { return }
            guard args.count <= LoomAssetValuePayload.Limits.widgetCallback.replyBytes else {
                return disconnected(reason: "the widget bridge payload was too large")
            }
            client.remotePreparedBridge(method: method, bytes: args.count) {
                (try? LoomAssetValuePayload.decode(args, limits: .widgetCallback))?.foundationObject as? [Any]
            }
        }
        func copyText(_ text: String) { current?.remoteCopyText(text) }
        func request(_ id: Int, data: String, wallet: Bool) { current?.remoteRequest(id: id, data: data, wallet: wallet) }
        func wallet(_ id: Int, payload: Data) {
            guard let client = current as? SandboxRemoteClient else { return }
            guard payload.count <= LoomAssetValuePayload.Limits.widgetCallback.replyBytes else {
                return disconnected(reason: "the widget wallet payload was too large")
            }
            client.remotePreparedWallet(id: id, bytes: payload.count) {
                (try? LoomAssetValuePayload.decode(payload, limits: .widgetCallback))?.foundationObject as? [Any]
            }
        }
        func storage(_ payload: Data) {
            guard let client = current as? SandboxRemoteClient else { return }
            guard payload.count <= LoomAssetValuePayload.Limits.widgetCallback.replyBytes else {
                return disconnected(reason: "the widget storage payload was too large")
            }
            client.remotePreparedStorage(bytes: payload.count) {
                (try? LoomAssetValuePayload.decode(payload, limits: .widgetCallback))?.foundationObject as? [String: Any]
            }
        }
        func resizeAnchor(_ edge: String) { current?.remoteResizeAnchor(edge) }
        func watchesPublicData(_ on: Bool) { current?.remoteWatchesPublicData(on) }
        func loaded() { current?.remoteLoaded() }

        func stats(_ values: Data) {
            guard let sink = current else { return }
            guard values.count <= 512 else { return disconnected(reason: "the widget stats payload was too large") }
            decode(on: sink, bytes: values.count) {
                guard let doubles = WidgetEngineXPCInterface.decode(doubles: values, max: 64), let stats = SandboxRemoteCoding.decodeStats(doubles) else { return }
                sink.remoteStats(stats)
            }
        }

        func died(_ reason: String) { disconnected(reason: reason) }
    }
}

final class WidgetEnginePriority {
    enum Change: Equatable {
        case hold
        case release
    }

    private let lock = NSLock()
    private let send: (Change) -> Void
    private var running = false
    private var shown = false
    private var held = false
    private var ended = false

    init(send: @escaping (Change) -> Void) {
        self.send = send
    }

    func started(visible: Bool) {
        update { running = true; shown = visible }
    }

    func visible(_ visible: Bool) {
        update { shown = visible }
    }

    func stopped() {
        update { running = false }
    }

    func closed() {
        lock.lock()
        ended = true
        held = false
        lock.unlock()
    }

    private func update(_ apply: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        apply()
        let wanted = running && shown && !ended
        guard wanted != held else { return }
        held = wanted
        send(wanted ? .hold : .release)
    }
}

public enum WidgetEngineXPC {
    public static func embeddedServiceName(in bundle: Bundle = .main) -> String? {
        let url = bundle.bundleURL.appendingPathComponent("Contents/XPCServices", isDirectory: true).appendingPathComponent(WidgetEngineXPCInterface.bundleName, isDirectory: true)
        return Bundle(url: url)?.bundleIdentifier
    }

    public static func install(resolvingServiceName serviceName: @escaping () -> String) {
        let name = ResolvedServiceName(serviceName)
        install(engine: { WidgetEngineXPCChannel(serviceName: name.value, features: $0, backend: $1) },
                validator: { RemoteWidgetValidator(serviceName: name.value, theme: $0, shared: $1, onDiag: $2) })
    }

    private final class ResolvedServiceName {
        private let lock = NSLock()
        private var resolve: (() -> String)?
        private var resolved: String?

        init(_ resolve: @escaping () -> String) {
            self.resolve = resolve
        }

        var value: String {
            lock.lock()
            defer { lock.unlock() }
            if let resolved {
                return resolved
            }
            let name = resolve?() ?? ""
            resolved = name
            resolve = nil
            return name
        }
    }

    private final class InitialHTML {
        var source: String?

        init(_ source: String) {
            self.source = source
        }
    }

    private static let initialHTMLKey = "Telegram.WidgetEngineXPC.InitialHTML"
    private static var installed = false

    private static func install(engine: @escaping (Set<String>, QuickJSBackend) -> WidgetEngineXPCChannel,
                                validator: @escaping (String, Bool, @escaping (String, String) -> Void) -> RemoteWidgetValidator) {
        QuickJSBackend.default = .nova
        SandboxEngine.remoteChannelFactory = { features, backend in
            let channel = engine(features, backend)
            if let initial = Thread.current.threadDictionary[initialHTMLKey] as? InitialHTML {
                channel.initialHTML = initial.source
                initial.source = nil
            }
            return channel
        }
        WidgetValidators.factory = { theme, _, shared, onDiag in validator(theme, shared, onDiag) }
        installed = true
    }

    public static func makePreviewHost(html: String, theme: WidgetTheme, width: CGFloat, options: WidgetHost.Options, renderer: Renderer) -> WidgetHost? {
        precondition(Thread.isMainThread)
        guard installed, !html.isEmpty, html.utf8.count <= 4 << 20 else { return nil }
        let initial = InitialHTML(html)
        let scope = Thread.current.threadDictionary
        guard scope[initialHTMLKey] == nil else { return nil }
        scope[initialHTMLKey] = initial
        defer { scope.removeObject(forKey: initialHTMLKey) }
        var options = options
        options.pools = false
        options.sideChannels = []
        guard let host = try? WidgetHost(html: "", theme: theme, width: width, options: options, rendererFactory: { _, _, _ in renderer }) else { return nil }
        guard initial.source == nil else {
            host.destroy()
            return nil
        }
        return host
    }
}
