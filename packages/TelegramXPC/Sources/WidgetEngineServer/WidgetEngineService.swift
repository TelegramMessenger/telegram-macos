import LoomAssetServer
import LoomAssetWire
import Foundation
import Security
import WidgetSandbox
import WidgetSandboxProtocol
import WidgetSandboxNova
import WidgetEngineCore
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

    func invalidateAll() {
        connectionsLock.lock()
        let all = connections.values.map { $0.connection }
        connectionsLock.unlock()
        all.forEach { $0.invalidate() }
    }

    var sessionsHoldingPriority: Int {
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

    public func validatorSession(for _: NSXPCConnection) -> WidgetValidatorSession {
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

extension SandboxRemoteServer: WidgetEngineRunner {
    package func apply(_ message: WidgetEngineMessage<SandboxConfig>) {
        switch message {
        case .prewarm: prewarm()
        case let .start(html, config): start(html: html, config: config)
        case let .event(json): event(json)
        case let .activationEvent(json, gesture): activationEvent(json, gesture: gesture)
        case let .frame(time): frame(time)
        case let .viewport(width, height, dpr): viewport(innerWidth: width, innerHeight: height, dpr: dpr)
        case let .resize(json): resize(json)
        case let .theme(name, params): theme(name, params: params)
        case let .contentSafeArea(values): if let area = SandboxRemoteCoding.safeArea(values) { contentSafeArea(area) }
        case let .data(chat, shared): setData(WidgetData(chatData: chat, publicData: shared))
        case let .visible(visible): setVisible(visible)
        case .press(began: true): pressBegan()
        case .press(began: false): pressEnded()
        case let .stop(reason): stop(reason: reason)
        case let .answer(id, answered, result, failure):
            guard let outcome = SandboxRemoteCoding.outcome(answered: answered, result: result, failure: failure) else { return }
            answer(request: id, outcome: outcome)
        case .collectGarbage: collectGarbage()
        }
    }
}

final class WidgetEngineSession: NSObject, WidgetEngineServiceXPC {
    private let core: WidgetEngineCore<SandboxRemoteServer>
    private let sink: ProxySink
    private let resources: SandboxResources

    init(connection: NSXPCConnection, sandboxed: Bool, resources: SandboxResources, requiredBackend: QuickJSBackend?) {
        self.sink = ProxySink(connection: connection)
        self.resources = resources
        self.core = WidgetEngineCore(sandboxed: sandboxed, requiredBackend: requiredBackend?.rawValue)
    }

    func close() { core.close() }

    var holdsPriority: Bool { core.holdsPriority }

    func holdPriority(_ reply: @escaping () -> Void) { core.holdPriority(reply) }

    func ping(_ reply: @escaping (Int32) -> Void) {
        reply(ProcessInfo.processInfo.processIdentifier)
    }

    func releasePriority() { core.releasePriority() }

    func open(features: String, backend: String, reply: @escaping (String?) -> Void) {
        reply(core.open(features: features, backend: backend) { (features, backend: QuickJSBackend) in
            let made = SandboxRemoteServer(sink: sink, features: features, resources: resources, backend: backend)
            made.engine.queue.operationWatchdog = { WidgetNativeWatchdog.shared.begin() }
            return made
        })
    }

    func prewarm() { core.send(.prewarm) }

    func start(html: String, config: SandboxConfigWire) {
        switch core.send(.start(html: html, config: config.config)) {
        case .invalid: sink.remoteDied("invalid widget start options")
        case .notOpen: sink.remoteDiag(kind: "engine-service", detail: "start before open")
        case nil: break
        }
    }

    func event(_ json: String) { core.send(.event(json)) }
    func activationEvent(_ json: String, gesture: Int) { core.send(.activationEvent(json, gesture: gesture)) }
    func frame(_ time: Double) { core.send(.frame(time)) }
    func viewport(width: Double, height: Double, dpr: Double) { core.send(.viewport(width: width, height: height, dpr: dpr)) }
    func resize(_ json: String) { core.send(.resize(json)) }
    func theme(_ theme: String, params: NSDictionary) { if let params = WidgetEngineXPCInterface.strings(params) { core.send(.theme(theme, params: params)) } }
    func contentSafeArea(_ area: Data) { if let values = WidgetEngineXPCInterface.decode(doubles: area, max: 6) { core.send(.contentSafeArea(values)) } }
    func setData(chatData: String?, publicData: String?) { core.send(.data(chat: chatData, public: publicData)) }
    func setVisible(_ visible: Bool) { core.send(.visible(visible)) }
    func press(began: Bool) { core.send(.press(began: began)) }
    func stop(_ reason: String) { core.send(.stop(reason)) }
    func answer(request id: Int, answered: Bool, result: String?, failure: String?) { core.send(.answer(request: id, answered: answered, result: result, failure: failure)) }

    func morph(_ html: String, reply: @escaping (Bool) -> Void) {
        guard let server = core.engine(for: .morph(html)) else { return reply(false) }
        server.morph(html: html, completion: reply)
    }

    func evaluate(_ code: String, reply: @escaping (String?) -> Void) {
        guard let server = core.engine(for: .evaluate(code)) else { return reply(nil) }
        server.evaluateTrusted(code, completion: reply)
    }

    func collectGarbage() { core.send(.collectGarbage) }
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
