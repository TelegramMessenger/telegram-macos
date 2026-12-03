import LoomAssetServer
import LoomAssetWire
import Foundation
import Security
import WidgetSandbox
import WidgetSandboxProtocol
import WidgetSandboxNova
import WidgetEngineXPC

public final class WidgetEngineService: NSObject, NSXPCListenerDelegate {
    public static func configured(resources: SandboxResources? = nil) -> WidgetEngineService {
        QuickJSBackend.useNovaEverywhere()
        let service = WidgetEngineService(resources: resources ?? embeddedResources() ?? .shared)
        service.requiredBackend = .nova
        return service
    }

    public var requiresSandbox = true
    public var requiredBackend: QuickJSBackend?
    private let resources: SandboxResources

    public init(resources: SandboxResources) {
        self.resources = resources
    }

    static func embeddedResources() -> SandboxResources? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent(SandboxResources.resourceBundleName), let bundle = Bundle(url: url) else {
            return nil
        }
        return SandboxResources(bundle: bundle)
    }

    private let connectionsLock = NSLock()
    private var connections: [ObjectIdentifier: (connection: NSXPCConnection, session: WidgetEngineSession)] = [:]

    public func invalidateAll() {
        connectionsLock.lock()
        let all = connections.values.map { $0.connection }
        connectionsLock.unlock()
        all.forEach { $0.invalidate() }
    }

    public var sessionsHoldingPriority: Int {
        connectionsLock.lock()
        let all = connections.values.map { $0.session }
        connectionsLock.unlock()
        return all.filter { $0.holdsPriority }.count
    }

    private var sandboxed: Bool {
        return !requiresSandbox || WidgetEngineSandbox.isSandboxed
    }

    public func engineSession(for connection: NSXPCConnection) -> (session: NSObject & WidgetEngineServiceXPC, close: () -> Void) {
        let session = WidgetEngineSession(connection: connection, sandboxed: sandboxed, resources: resources, requiredBackend: requiredBackend)
        let key = ObjectIdentifier(connection)
        connectionsLock.lock()
        connections[key] = (connection, session)
        connectionsLock.unlock()
        return (session, { [weak self, weak session] in
            session?.close()
            self?.connectionsLock.lock()
            self?.connections.removeValue(forKey: key)
            self?.connectionsLock.unlock()
        })
    }

    public func validatorSession(for connection: NSXPCConnection) -> WidgetValidatorSession {
        return WidgetValidatorSession(sandboxed: sandboxed, resources: resources, requiredBackend: requiredBackend)
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = WidgetEngineXPCInterface.service()
        connection.remoteObjectInterface = WidgetEngineXPCInterface.client()
        let made = engineSession(for: connection)
        connection.exportedObject = made.session
        connection.invalidationHandler = made.close
        connection.interruptionHandler = made.close
        connection.resume()
        return true
    }
}

final class WidgetEngineSession: NSObject, WidgetEngineServiceXPC {
    private let lock = NSLock()
    private var server: SandboxRemoteServer?
    private let sink: ProxySink
    private let sandboxed: Bool
    private let resources: SandboxResources
    private let requiredBackend: QuickJSBackend?
    private var priorityHold: (() -> Void)?

    init(connection: NSXPCConnection, sandboxed: Bool, resources: SandboxResources, requiredBackend: QuickJSBackend?) {
        self.sink = ProxySink(connection: connection)
        self.sandboxed = sandboxed
        self.resources = resources
        self.requiredBackend = requiredBackend
    }

    private var current: SandboxRemoteServer? {
        lock.lock()
        defer { lock.unlock() }
        return server
    }

    func close() {
        lock.lock()
        let server = self.server
        self.server = nil
        let hold = priorityHold
        priorityHold = nil
        lock.unlock()
        server?.close()
        hold?()
    }

    var holdsPriority: Bool {
        lock.lock()
        defer { lock.unlock() }
        return priorityHold != nil
    }

    func holdPriority(_ reply: @escaping () -> Void) {
        lock.lock()
        let previous = priorityHold
        priorityHold = reply
        lock.unlock()
        previous?()
    }

    func ping(_ reply: @escaping (Int32) -> Void) {
        reply(ProcessInfo.processInfo.processIdentifier)
    }

    func releasePriority() {
        lock.lock()
        let hold = priorityHold
        priorityHold = nil
        lock.unlock()
        hold?()
    }

    func open(features: String, backend: String, reply: @escaping (String?) -> Void) {
        guard features.utf8.count <= 4096, backend.utf8.count <= 64 else { return reply("invalid widget options") }
        guard sandboxed else {
            reply("the widget engine service is not sandboxed")
            return
        }
        guard let backend = QuickJSBackend(rawValue: backend) else {
            reply("unknown widget engine backend")
            return
        }
        if let requiredBackend, backend != requiredBackend {
            reply("the widget engine service runs only \(requiredBackend.rawValue)")
            return
        }
        lock.lock()
        if let server, server.engine.backend != backend {
            lock.unlock()
            reply("the widget engine backend is already set")
            return
        }
        if server == nil {
            let made = SandboxRemoteServer(sink: sink, features: WidgetEngineXPCInterface.decode(features: features), resources: resources, backend: backend)
            made.engine.queue.operationWatchdog = { WidgetNativeWatchdog.shared.begin() }
            server = made
        }
        lock.unlock()
        reply(nil)
    }

    func prewarm() { current?.prewarm() }

    func start(html: String, config: SandboxConfigWire) {
        let decoded = config.config
        guard html.utf8.count <= 4 << 20 else {
            sink.remoteDied("invalid widget start options")
            return
        }
        guard let server = current else {
            sink.remoteDiag(kind: "engine-service", detail: "start before open")
            return
        }
        server.start(html: html, config: decoded)
    }

    func event(_ json: String) { if json.utf8.count <= 1 << 20 { current?.event(json) } }
    func activationEvent(_ json: String, gesture: Int) { if json.utf8.count <= 1 << 20 { current?.activationEvent(json, gesture: gesture) } }
    func frame(_ time: Double) { if time.isFinite { current?.frame(time) } }
    func viewport(width: Double, height: Double, dpr: Double) {
        guard width.isFinite, height.isFinite, dpr.isFinite, width > 0, width <= 4096, height > 0, height <= 16384, dpr >= 1, dpr <= 4 else { return }
        current?.viewport(innerWidth: width, innerHeight: height, dpr: dpr)
    }
    func resize(_ json: String) { if json.utf8.count <= 1 << 20 { current?.resize(json) } }
    func theme(_ theme: String, params: NSDictionary) {
        guard theme.utf8.count <= 64, let params = WidgetEngineXPCInterface.strings(params) else { return }
        current?.theme(theme, params: params)
    }

    func contentSafeArea(_ area: Data) {
        guard let values = WidgetEngineXPCInterface.decode(doubles: area, max: 6), let area = SandboxRemoteCoding.safeArea(values) else { return }
        current?.contentSafeArea(area)
    }

    func setData(chatData: String?, publicData: String?) {
        guard (chatData?.utf8.count ?? 0) <= 1 << 20, (publicData?.utf8.count ?? 0) <= 1 << 20 else { return }
        current?.setData(WidgetData(chatData: chatData, publicData: publicData))
    }

    func setVisible(_ visible: Bool) { current?.setVisible(visible) }

    func press(began: Bool) {
        if began {
            current?.pressBegan()
        } else {
            current?.pressEnded()
        }
    }

    func stop(_ reason: String) { if reason.utf8.count <= 4096 { current?.stop(reason: reason) } }

    func answer(request id: Int, answered: Bool, result: String?, failure: String?) {
        guard (failure?.utf8.count ?? 0) <= 64, let outcome = SandboxRemoteCoding.outcome(answered: answered, result: result, failure: failure) else { return }
        current?.answer(request: id, outcome: outcome)
    }

    func morph(_ html: String, reply: @escaping (Bool) -> Void) {
        guard html.utf8.count <= 4 << 20, let server = current else { return reply(false) }
        server.morph(html: html, completion: reply)
    }

    func evaluate(_ code: String, reply: @escaping (String?) -> Void) {
        guard code.utf8.count <= 1 << 20, let server = current else { return reply(nil) }
        server.evaluateTrusted(code, completion: reply)
    }

    func collectGarbage() { current?.collectGarbage() }
}

final class ProxySink: SandboxRemoteSink {
    private let proxy: WidgetEngineClientXPC?
    private let synchronous: WidgetEngineClientXPC?

    init(connection: NSXPCConnection) {
        self.proxy = connection.remoteObjectProxyWithErrorHandler { _ in } as? WidgetEngineClientXPC
        self.synchronous = connection.synchronousRemoteObjectProxyWithErrorHandler { _ in } as? WidgetEngineClientXPC
    }

    func remoteTaskStarted() { proxy?.taskStarted() }
    func remoteTaskCompleted() { proxy?.taskCompleted() }
    func remoteOps(_ json: String, canvas: [Int: WidgetCanvasBatch]) { proxy?.ops(json, canvas: canvas.isEmpty ? nil : SandboxRemoteCoding.encode(canvas: canvas)) }

    func remoteBinaryOps(_ payload: BinaryOpsPayload, canvas: [Int: WidgetCanvasBatch]) {
        let encoded = SandboxRemoteCoding.encode(binary: payload)
        proxy?.binaryOps(words: encoded.words, strings: encoded.strings, canvas: canvas.isEmpty ? nil : SandboxRemoteCoding.encode(canvas: canvas))
    }

    func remoteQuery(_ json: String) -> (json: String, binary: Data?) {
        var answer: (json: String, binary: Data?) = ("{\"error\":\"dead\"}", nil)
        guard let synchronous = synchronous else {
            return answer
        }
        synchronous.query(json) { value, binary in
            answer = (value, binary)
        }
        return answer
    }

    func remoteListen(_ json: String) { proxy?.listen(json) }
    func remotePreventDefault(_ json: String) { proxy?.preventDefault(json) }
    func remoteAnim(_ json: String) { proxy?.anim(json) }
    func remoteRequestsFrame() { proxy?.requestsFrame() }
    func remoteLog(level: String, text: String) { proxy?.log(level, text: text) }
    func remoteDiag(kind: String, detail: String) { proxy?.diag(kind, detail: detail) }
    func remoteBridge(method: String, argsJson: String) {
        guard method.utf8.count <= 64 else { return }
        proxy?.bridge(method, args: Self.preparedJSON(Data(argsJson.utf8)))
    }
    func remoteCopyText(_ text: String) { proxy?.copyText(text) }
    func remoteRequest(id: Int, data: String, wallet: Bool) { proxy?.request(id, data: data, wallet: wallet) }
    func remoteWallet(id: Int, payload: Data) {
        proxy?.wallet(id, payload: Self.preparedJSON(payload))
    }
    func remoteStorage(_ commitJson: String) {
        let maximumCharacters = 2 * 12 * SdkPolicy.storageQuotaBytes + 64
        let payload = commitJson.utf16.count <= maximumCharacters ? Self.preparedJSON(Data(commitJson.utf8)) : Data()
        proxy?.storage(payload)
    }

    private static func preparedJSON(_ data: Data) -> Data {
        let limits = LoomAssetValuePayload.Limits.widgetCallback
        guard let value = try? LoomAssetJSONParser.parse(data, limits: limits, requiresRecord: false) else { return Data() }
        return (try? LoomAssetValuePayload.encode(value, limits: limits)) ?? Data()
    }
    func remoteResizeAnchor(_ edge: String) { proxy?.resizeAnchor(edge) }
    func remoteWatchesPublicData(_ on: Bool) { proxy?.watchesPublicData(on) }
    func remoteLoaded() { proxy?.loaded() }
    func remoteStats(_ stats: SandboxStats) { proxy?.stats(WidgetEngineXPCInterface.encode(doubles: SandboxRemoteCoding.encode(stats: stats))) }
    func remoteDied(_ reason: String) { proxy?.died(reason) }
    func remoteDisconnected() {}
}

public enum WidgetEngineSandbox {
    public static let isSandboxed: Bool = {
        return hasSandboxEntitlement && hasContainer && !canListUserHome
    }()

    static var hasSandboxEntitlement: Bool {
        guard let task = SecTaskCreateFromSelf(nil), let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil) else {
            return false
        }
        return (value as? Bool) == true
    }

    static var hasContainer: Bool {
        return ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    static var canListUserHome: Bool {
        guard let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir else {
            return true
        }
        guard let directory = opendir(home) else {
            return false
        }
        closedir(directory)
        return true
    }
}
