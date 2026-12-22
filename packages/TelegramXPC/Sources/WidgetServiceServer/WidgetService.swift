import Foundation
import ServiceSandbox
import WidgetEngineCore
import WidgetEngineXPC
import WidgetEngineServer
import WidgetRenderCore
import WidgetRenderXPC
import WidgetRenderServer
import WidgetSandbox

@objc public protocol WidgetServiceXPC: WidgetEngineServiceXPC, WidgetRenderServiceXPC, WidgetValidatorServiceXPC, WidgetPayloadServiceXPC {}

@objc public protocol WidgetServiceClientXPC: WidgetEngineClientXPC, WidgetRenderClientXPC {}

enum WidgetServiceXPCInterface {
    static func service() -> NSXPCInterface {
        return NSXPCInterface(with: WidgetServiceXPC.self)
    }

    static func client() -> NSXPCInterface {
        return NSXPCInterface(with: WidgetServiceClientXPC.self)
    }
}

public final class WidgetService: NSObject, NSXPCListenerDelegate {
    public static func run() -> Never {
        WidgetRenderService.prepareApplication()
        let service = WidgetService(engines: .configured(), renders: WidgetRenderService())
        let listener = NSXPCListener.service()
        listener.delegate = service
        withExtendedLifetime(service) { listener.resume() }
        exit(EXIT_FAILURE)
    }

    public let engines: WidgetEngineService
    public let renders: WidgetRenderService
    private let lock = NSLock()
    private var sessions: [ObjectIdentifier: WidgetServiceSession] = [:]

    public init(engines: WidgetEngineService, renders: WidgetRenderService) {
        self.engines = engines
        self.renders = renders
    }

    var openSessions: [WidgetServiceSession.Kind?] {
        lock.lock()
        defer { lock.unlock() }
        return sessions.values.map { $0.kind }
    }

    func invalidateAll() {
        lock.lock()
        let all = sessions.values.compactMap { $0.connection }
        lock.unlock()
        all.forEach { $0.invalidate() }
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = WidgetServiceXPCInterface.service()
        connection.remoteObjectInterface = WidgetServiceXPCInterface.client()
        let session = WidgetServiceSession(service: self, connection: connection)
        connection.exportedObject = session
        let key = ObjectIdentifier(connection)
        lock.lock()
        sessions[key] = session
        lock.unlock()
        connection.invalidationHandler = { [weak self] in
            session.end()
            self?.lock.lock()
            self?.sessions.removeValue(forKey: key)
            self?.lock.unlock()
        }
        connection.interruptionHandler = {
            session.end()
        }
        connection.resume()
        return true
    }
}

public final class WidgetServiceSession: NSObject, WidgetServiceXPC {
    private static let payloadWorkers: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private static let payloadLock = NSLock()
    private static var payloadBytes = 0
    private static var payloadCount = 0

    public func decodePayload(_ payload: Data, gzipOnly: Bool, reply: @escaping (String?) -> Void) {
        guard !service.engines.requiresSandbox || ServiceSandbox.isActive,
              !payload.isEmpty, payload.count <= WidgetPayloadDecoder.maximumBytes else { reply(nil); return }
        guard binding.isUnbound else { reply(nil); return }
        Self.payloadLock.lock()
        let admitted = Self.payloadCount < 64 && Self.payloadBytes <= 64 * 1024 * 1024 - payload.count
        if admitted { Self.payloadCount += 1; Self.payloadBytes += payload.count }
        Self.payloadLock.unlock()
        guard admitted else { reply(nil); return }
        Self.payloadWorkers.addOperation {
            let html = autoreleasepool { WidgetPayload.decode(payload, gzipOnly: gzipOnly) }
            Self.payloadLock.lock()
            Self.payloadCount -= 1
            Self.payloadBytes -= payload.count
            Self.payloadLock.unlock()
            reply(html)
        }
    }

    public enum Kind: Equatable {
        case engine
        case render
        case validator
    }

    private enum Role: WidgetSessionRole {
        case engine(NSObject & WidgetEngineServiceXPC, () -> Void)
        case render(NSObject & WidgetRenderServiceXPC, () -> Void)
        case validator(WidgetValidatorSession)

        var kind: Kind {
            switch self {
            case .engine: return .engine
            case .render: return .render
            case .validator: return .validator
            }
        }

        func close() {
            switch self {
            case .engine(_, let close), .render(_, let close): close()
            case .validator(let session): session.close()
            }
        }
    }

    private unowned let service: WidgetService
    public private(set) weak var connection: NSXPCConnection?
    private let binding = WidgetSessionBinding<Role>()

    init(service: WidgetService, connection: NSXPCConnection) {
        self.service = service
        self.connection = connection
    }

    var kind: Kind? { binding.current?.kind }

    func end() { binding.end() }

    private func bind(_ kind: Kind) -> Role? {
        switch binding.bind(kind, make: { connection.map { make(kind, for: $0) } }) {
        case .bound(let role):
            return role
        case .conflict:
            connection?.invalidate()
            return nil
        case .ended:
            return nil
        }
    }

    private func make(_ kind: Kind, for connection: NSXPCConnection) -> Role {
        switch kind {
        case .engine:
            let session = service.engines.engineSession(for: connection)
            return .engine(session.session, session.close)
        case .render:
            let session = service.renders.renderSession(for: connection)
            return .render(session.session, session.close)
        case .validator:
            return .validator(service.engines.validatorSession(for: connection))
        }
    }

    private var engine: WidgetEngineServiceXPC? {
        if case .engine(let session, _) = bind(.engine) { return session }
        return nil
    }

    private var render: WidgetRenderServiceXPC? {
        if case .render(let session, _) = bind(.render) { return session }
        return nil
    }

    private var validator: WidgetValidatorServiceXPC? {
        if case .validator(let session) = bind(.validator) { return session }
        return nil
    }

    public func setVisible(_ visible: Bool) {
        switch binding.current {
        case .engine(let session, _): session.setVisible(visible)
        case .render(let session, _): session.setVisible(visible)
        case .validator, nil: break
        }
    }

    public func open(features: String, backend: String, reply: @escaping (String?) -> Void) {
        guard let engine else { return reply("this connection is not a widget engine") }
        engine.open(features: features, backend: backend, reply: reply)
    }

    public func prewarm() { engine?.prewarm() }
    public func start(html: String, config: SandboxConfigWire) { engine?.start(html: html, config: config) }
    public func event(_ json: String) { engine?.event(json) }
    public func activationEvent(_ json: String, gesture: Int) { engine?.activationEvent(json, gesture: gesture) }
    public func frame(_ time: Double) { engine?.frame(time) }
    public func viewport(width: Double, height: Double, dpr: Double) { engine?.viewport(width: width, height: height, dpr: dpr) }
    public func resize(_ json: String) { engine?.resize(json) }
    public func theme(_ theme: String, params: NSDictionary) { engine?.theme(theme, params: params) }
    public func contentSafeArea(_ area: Data) { engine?.contentSafeArea(area) }
    public func setData(chatData: String?, publicData: String?) { engine?.setData(chatData: chatData, publicData: publicData) }
    public func press(began: Bool) { engine?.press(began: began) }
    public func stop(_ reason: String) { engine?.stop(reason) }
    public func answer(request id: Int, answered: Bool, result: String?, failure: String?) { engine?.answer(request: id, answered: answered, result: result, failure: failure) }

    public func morph(_ html: String, reply: @escaping (Bool) -> Void) {
        guard let engine else { return reply(false) }
        engine.morph(html, reply: reply)
    }

    public func evaluate(_ code: String, reply: @escaping (String?) -> Void) {
        guard let engine else { return reply(nil) }
        engine.evaluate(code, reply: reply)
    }

    public func collectGarbage() { engine?.collectGarbage() }

    public func holdPriority(_ reply: @escaping () -> Void) {
        guard let engine else { return reply() }
        engine.holdPriority(reply)
    }

    public func releasePriority() { engine?.releasePriority() }

    public func ping(_ reply: @escaping (Int32) -> Void) {
        reply(ProcessInfo.processInfo.processIdentifier)
    }

    public func open(theme: String, width: Double, scale: Double, settings: Data, reply: @escaping (String?) -> Void) {
        guard let render else { return reply("this connection is not a widget renderer") }
        render.open(theme: theme, width: width, scale: scale, settings: settings, reply: reply)
    }

    public func prewarm(width: Double, scale: Double) { render?.prewarm(width: width, scale: scale) }
    public func load() { render?.load() }
    public func send(_ json: String) { render?.send(json) }
    public func setTheme(_ theme: String) { render?.setTheme(theme) }
    public func setSize(width: Double, height: Double, scale: Double) { render?.setSize(width: width, height: height, scale: scale) }
    public func setViewport(top: Double, height: Double) { render?.setViewport(top: top, height: height) }
    public func update(settings: Data) { render?.update(settings: settings) }
    public func input(_ event: Data) { render?.input(event) }

    public func ask(_ request: Data, reply: @escaping (Data) -> Void) {
        guard let render else { return reply(Data()) }
        render.ask(request, reply: reply)
    }

    public func shown(frame: Int) { render?.shown(frame: frame) }
    public func destroy() { render?.destroy() }

    public func validatorOpen(theme: String, shared: Bool, icons: Bool, reply: @escaping (String?) -> Void) {
        guard let validator else { return reply("this connection is not a widget validator") }
        validator.validatorOpen(theme: theme, shared: shared, icons: icons, reply: reply)
    }

    public func validatorSend(_ request: Data) { validator?.validatorSend(request) }

    public func validatorCall(_ request: Data, reply: @escaping (Data) -> Void) {
        guard let validator else { return reply(Data()) }
        validator.validatorCall(request, reply: reply)
    }
}
