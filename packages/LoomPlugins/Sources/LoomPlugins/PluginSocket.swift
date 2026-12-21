import Foundation
import LoomAssetClient
import LoomAssetWire
import LoomCore

enum LoomPluginSocketLimits {
    static let perPlugin = 2
    static let hosts = 4
    static let urlBytes = 2048
    static let nameBytes = 32
    static let incomingBytes = 64 << 10
    static let outgoingBytes = 16 << 10
    static let receivesPerSecond = 60
    static let sendsPerSecond = 30
    static let sendBytesPerSecond = 128 << 10
    static let pendingSendBytes = 256 << 10
    static let keptMessages = 32
    static let keptBytes = 256 << 10
    static let connectTimeout: TimeInterval = 10
    static let pingInterval: TimeInterval = 25
    static let stableAfter: TimeInterval = 10
    static let longestRetry: TimeInterval = 60

    static func backoff(attempt: Int, jitter: Double) -> TimeInterval {
        let exponent = min(max(attempt, 1) - 1, 6)
        let base = min(longestRetry, Double(1 << exponent))
        return base * (1 + min(max(jitter, 0), 0.25))
    }
}

public enum LoomPluginSocketFrame: Equatable {
    case text(String)
    case binary(Data)

    var byteCount: Int {
        switch self {
        case let .text(text): return text.utf8.count
        case let .binary(data): return data.count
        }
    }
}

public enum LoomPluginSocketEvent: Equatable {
    case opened
    case received(LoomPluginSocketFrame)
    case closed(code: Int, reason: String)
}

public protocol LoomPluginSocketConnection: AnyObject {
    func send(_ frame: LoomPluginSocketFrame, complete: @escaping (Bool) -> Void)
    func close(code: Int)
}

public protocol LoomPluginSocketTransport: AnyObject {
    func connect(_ url: URL, events: @escaping (LoomPluginSocketEvent) -> Void) -> LoomPluginSocketConnection
}

enum LoomPluginSocketURL {
    static func url(_ text: String) -> URL? {
        LoomPluginNetwork.validatedURL(text, scheme: "wss", maxBytes: LoomPluginSocketLimits.urlBytes)
    }

    static func validName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard (1...LoomPluginSocketLimits.nameBytes).contains(bytes.count) else { return false }
        return bytes.allSatisfy { (97...122).contains($0) || (65...90).contains($0) || (48...57).contains($0) || $0 == 95 || $0 == 45 }
    }
}

public final class LoomPluginSockets {
    public var transport: LoomPluginSocketTransport?
    public var parse: (Data) throws -> LoomAssetValue = { try LoomAssetClient.shared.value($0, operation: .json) }
    public var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    public var clock: () -> Date = Date.init
    public var retryDelay: (Int) -> TimeInterval = { LoomPluginSocketLimits.backoff(attempt: $0, jitter: Double.random(in: 0...0.25)) }
    public private(set) var suspended = false
    let parseQueue = DispatchQueue(label: "LoomPlugins.socket", qos: .userInitiated)
    private var sockets: [ObjectIdentifier: LoomPluginSocket] = [:]

    public init(transport: LoomPluginSocketTransport? = LoomPluginSockets.systemTransport()) { self.transport = transport }

    public static func systemTransport() -> LoomPluginSocketTransport? {
        if #available(macOS 10.15, *) { return LoomPluginSocketURLSession() }
        return nil
    }

    public func count(plugin id: String) -> Int { sockets.values.filter { $0.pluginID == id && $0.holdsSlot }.count }

    public func setSuspended(_ suspended: Bool) {
        guard self.suspended != suspended else { return }
        self.suspended = suspended
        for socket in Array(sockets.values) { if suspended { socket.pause() } else { socket.resume() } }
    }

    func add(_ socket: LoomPluginSocket) { sockets[ObjectIdentifier(socket)] = socket }
    func remove(_ socket: LoomPluginSocket) { sockets[ObjectIdentifier(socket)] = nil }
    func socket(owner: AnyObject, name: String) -> LoomPluginSocket? { sockets.values.first { $0.owner === owner && $0.name == name && $0.holdsSlot } }
    func named(owner: AnyObject, name: String) -> Bool { sockets.values.contains { $0.owner === owner && $0.name == name } }
}

final class LoomPluginSocket {
    enum State: String {
        case idle, connecting, open, closed
    }

    let pluginID: String
    let name: String
    weak var owner: AnyObject?
    private weak var hub: LoomPluginSockets?
    private let url: URL?
    private let json: Bool
    private let allowed: () -> Bool
    private let emit: (Value) -> Void
    private var connection: LoomPluginSocketConnection?
    private var generation = 0
    private(set) var state: State = .idle
    private var reason = ""
    private var code = 0
    private var attempt = 0
    private var retryAt: TimeInterval?
    private var retryWork: DispatchWorkItem?
    private var connectWork: DispatchWorkItem?
    private var openedAt: TimeInterval?
    private var messages: [Value] = []
    private var keptSizes: [Int] = []
    private var sequence = 0
    private var receives: [TimeInterval] = []
    private var sends: [(time: TimeInterval, bytes: Int)] = []
    private var pendingBytes = 0
    private(set) var holdsSlot = false
    private var stopped = false

    init(hub: LoomPluginSockets, owner: AnyObject, pluginID: String, name: String, url: URL?, json: Bool,
         allowed: @escaping () -> Bool, emit: @escaping (Value) -> Void) {
        self.hub = hub; self.owner = owner; self.pluginID = pluginID; self.name = name
        self.url = url; self.json = json; self.allowed = allowed; self.emit = emit
    }

    var value: Value {
        let retryIn = (state == .connecting && connection == nil)
            ? retryAt.flatMap { at in hub.map { max(1, Int((at - $0.uptime()).rounded(.up))) } } ?? 0
            : 0
        return .record([
            "state": .string(state.rawValue), "reason": .string(reason), "code": .int(code),
            "attempt": .int(attempt), "retryIn": .int(retryIn),
            "messages": .list(messages), "last": messages.last ?? .null, "received": .int(sequence)
        ])
    }

    func refuse(_ reason: String) { state = .closed; self.reason = reason; emit(value) }

    func start() {
        guard url != nil else { state = .idle; emit(value); return }
        holdsSlot = true; connect()
    }

    func stop() {
        guard !stopped else { return }
        stopped = true; tearDown(code: 1001); holdsSlot = false; hub?.remove(self)
    }

    func closeByPlugin() {
        guard holdsSlot else { return }
        tearDown(code: 1000); holdsSlot = false; finish(reason: "plugin", code: 1000)
    }

    func pause() {
        guard holdsSlot else { return }
        tearDown(code: 1001); refuse("background")
    }

    func resume() {
        guard holdsSlot, !stopped, state == .closed, reason == "background" else { return }
        attempt = 0; connect()
    }

    private func tearDown(code: Int) {
        generation += 1
        retryWork?.cancel(); retryWork = nil; connectWork?.cancel(); connectWork = nil
        retryAt = nil; pendingBytes = 0
        if let connection { self.connection = nil; connection.close(code: code) }
    }

    private func finish(reason: String, code: Int) {
        state = .closed; self.reason = reason; self.code = code; retryAt = nil; emit(value)
    }

    private func connect() {
        guard !stopped, let url, let hub else { return }
        retryWork = nil; retryAt = nil
        guard !hub.suspended else { refuse("background"); return }
        guard allowed() else { holdsSlot = false; finish(reason: "denied", code: 0); return }
        guard let transport = hub.transport else { holdsSlot = false; finish(reason: "unsupported", code: 0); return }
        generation += 1
        let current = generation
        state = .connecting; reason = attempt == 0 ? "" : reason; openedAt = nil
        receives.removeAll(); sends.removeAll(); pendingBytes = 0; emit(value)
        connection = transport.connect(url) { [weak self] event in onMain { self?.handle(event, generation: current) } }
        let work = DispatchWorkItem { [weak self] in
            if let self, self.generation == current, self.state == .connecting { self.lost(code: 1006, reason: "timeout") }
        }
        connectWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + LoomPluginSocketLimits.connectTimeout, execute: work)
    }

    private func handle(_ event: LoomPluginSocketEvent, generation current: Int) {
        guard current == generation, !stopped, let hub else { return }
        switch event {
        case .opened:
            guard state == .connecting else { return }
            connectWork?.cancel(); connectWork = nil
            state = .open; reason = ""; code = 0; openedAt = hub.uptime(); emit(value)
        case let .received(frame):
            guard state == .open else { return }
            guard frame.byteCount <= LoomPluginSocketLimits.incomingBytes else { lost(code: 1009, reason: "tooLarge"); return }
            let now = hub.uptime()
            receives = receives.filter { now - $0 < 1 }
            guard receives.count < LoomPluginSocketLimits.receivesPerSecond else { lost(code: 1008, reason: "flood"); return }
            receives.append(now)
            deliver(frame, generation: current)
        case let .closed(code, reason):
            guard state == .connecting || state == .open else { return }
            connection = nil
            if code == 1008 || (4000...4999).contains(code) {
                tearDown(code: code); holdsSlot = false; finish(reason: "server", code: code); return
            }
            lost(code: code, reason: reason)
        }
    }

    private func lost(code: Int, reason: String) {
        guard let hub else { return }
        let stable = openedAt.map { hub.uptime() - $0 >= LoomPluginSocketLimits.stableAfter } ?? false
        tearDown(code: code == 1006 ? 1001 : code)
        attempt = stable ? 1 : attempt + 1
        state = .connecting
        self.reason = reason
        self.code = code
        let delay = hub.retryDelay(attempt)
        retryAt = hub.uptime() + delay
        let current = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == current else { return }
            self.connect()
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        emit(value)
    }

    private func deliver(_ frame: LoomPluginSocketFrame, generation current: Int) {
        guard let hub else { return }
        let at = Int(hub.clock().timeIntervalSince1970 * 1000)
        let parse = hub.parse
        let json = self.json
        hub.parseQueue.async { [weak self] in
            let message: (fields: [String: Value], bytes: Int)
            switch frame {
            case let .binary(data):
                message = (["kind": .string("binary"), "base64": .string(data.base64EncodedString())], data.count)
            case let .text(text):
                if json, let parsed = try? parse(Data(text.utf8)) {
                    message = (["kind": .string("json"), "value": parsed.loomValue], text.utf8.count)
                } else {
                    message = (["kind": .string(json ? "invalid" : "text"), "text": .string(text)], text.utf8.count)
                }
            }
            DispatchQueue.main.async { self?.append(message.fields, bytes: message.bytes, at: at, generation: current) }
        }
    }

    private func append(_ fields: [String: Value], bytes: Int, at: Int, generation current: Int) {
        guard current == generation, state == .open, !stopped else { return }
        sequence += 1
        var record = fields
        record["seq"] = .int(sequence)
        record["at"] = .int(at)
        messages.append(.record(LoomRecord(record)))
        keptSizes.append(bytes)
        while messages.count > LoomPluginSocketLimits.keptMessages || (messages.count > 1 && keptSizes.reduce(0, +) > LoomPluginSocketLimits.keptBytes) {
            messages.removeFirst()
            keptSizes.removeFirst()
        }
        emit(value)
    }

    func send(_ value: Value, complete: @escaping (Bool) -> Void) {
        guard state == .open, let connection, let hub, allowed(), let frame = Self.frame(value) else {
            complete(false)
            return
        }
        let bytes = frame.byteCount
        let now = hub.uptime()
        sends = sends.filter { now - $0.time < 1 }
        guard sends.count < LoomPluginSocketLimits.sendsPerSecond,
              sends.reduce(0, { $0 + $1.bytes }) + bytes <= LoomPluginSocketLimits.sendBytesPerSecond,
              pendingBytes + bytes <= LoomPluginSocketLimits.pendingSendBytes else {
            complete(false)
            return
        }
        sends.append((now, bytes))
        pendingBytes += bytes
        let current = generation
        connection.send(frame) { [weak self] sent in
            onMain {
                guard let self, self.generation == current else { complete(false); return }
                self.pendingBytes = max(0, self.pendingBytes - bytes)
                complete(sent)
            }
        }
    }

    static func frame(_ value: Value) -> LoomPluginSocketFrame? {
        let text: String
        if let string = value.asString {
            text = string
        } else {
            guard value != .null, let converted = LoomAssetValue(value, limits: .json), let encoded = LoomPluginBot.json(converted) else { return nil }
            text = encoded
        }
        guard !text.isEmpty, text.utf8.count <= LoomPluginSocketLimits.outgoingBytes else { return nil }
        return .text(text)
    }
}

extension LoomPluginSession {
    func installSockets(_ libraries: LoomLibraries) {
        libraries.implementSource("socket.connect") { [weak self] args, _, emit in
            guard let self else { return {} }
            return self.connectSocket(args, emit: emit)
        }
        libraries.implementAction("socket.send") { [weak self] args, _ in
            guard let self, args.count > 1, let name = args[0].asString else { return }
            self.socketHub?.socket(owner: self, name: name)?.send(args[1]) { _ in }
        }
        libraries.implementAsync("socket.send") { [weak self] args, call in
            guard let self, args.count > 1, let name = args[0].asString,
                  let socket = self.socketHub?.socket(owner: self, name: name) else { call.reply(.bool(false)); return }
            socket.send(args[1]) { call.reply(.bool($0)) }
        }
        libraries.implementAction("socket.close") { [weak self] args, _ in
            guard let self, let name = args.first?.asString else { return }
            self.socketHub?.socket(owner: self, name: name)?.closeByPlugin()
        }
    }

    private func connectSocket(_ args: [Value], emit: @escaping (Value) -> Void) -> () -> Void {
        let name = args.first?.asString ?? ""
        let raw = args.count > 1 ? args[1].asString ?? "" : ""
        let format = args.count > 2 ? args[2].asString ?? "text" : "text"
        let refuse: (String) -> () -> Void = { reason in
            emit(.record(["state": .string("closed"), "reason": .string(reason), "code": .int(0), "attempt": .int(0), "retryIn": .int(0),
                          "messages": .list([]), "last": .null, "received": .int(0)]))
            return {}
        }
        guard let hub = socketHub, !context.point.background else { return refuse("unavailable") }
        guard LoomPluginSocketURL.validName(name), format == "text" || format == "json" else { return refuse("invalid") }
        guard !hub.named(owner: self, name: name) else { return refuse("duplicateName") }
        let url: URL?
        if raw.isEmpty {
            url = nil
        } else {
            guard let parsed = LoomPluginSocketURL.url(raw), let host = parsed.host else { return refuse("invalidURL") }
            guard manifest.socketAllowlist.contains(host) else { return refuse("undeclared") }
            url = parsed
        }
        let grant = url?.host.map { LoomPluginManifest.socketPermission + ":" + $0 } ?? ""
        let socket = LoomPluginSocket(hub: hub, owner: self, pluginID: id, name: name, url: url, json: format == "json",
                                      allowed: { [weak self] in self?.allows(grant) == true }, emit: emit)
        hub.add(socket)
        if url != nil {
            guard hub.count(plugin: id) < LoomPluginSocketLimits.perPlugin else {
                socket.refuse("limit")
                return { socket.stop() }
            }
            guard authorize(grant, "socket.connect") else {
                socket.refuse("denied")
                return { socket.stop() }
            }
        }
        socket.start()
        return { socket.stop() }
    }
}

@available(macOS 10.15, *)
final class LoomPluginSocketURLSession: LoomPluginSocketTransport {
    func connect(_ url: URL, events: @escaping (LoomPluginSocketEvent) -> Void) -> LoomPluginSocketConnection {
        let connection = Connection(events: events)
        connection.start(url)
        return connection
    }

    final class Connection: NSObject, LoomPluginSocketConnection, URLSessionWebSocketDelegate, @unchecked Sendable {
        private var session: URLSession?
        private var task: URLSessionWebSocketTask?
        private var events: ((LoomPluginSocketEvent) -> Void)?
        private var refusal: String?
        private var ping: Timer?
        private var host: String?
        private var schemes: Set<String> = []

        init(events: @escaping (LoomPluginSocketEvent) -> Void) {
            self.events = events
        }

        func start(_ url: URL) {
            let config = LoomPluginNetwork.ephemeralSessionConfiguration(requestTimeout: 24 * 3600, resourceTimeout: 7 * 24 * 3600)
            let session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
            self.session = session; host = url.host; schemes = url.scheme == "wss" ? ["wss", "https"] : ["ws", "http"]
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 24 * 3600)
            request.httpShouldHandleCookies = false
            let task = session.webSocketTask(with: request)
            task.maximumMessageSize = LoomPluginSocketLimits.incomingBytes
            self.task = task; task.resume()
        }

        func send(_ frame: LoomPluginSocketFrame, complete: @escaping (Bool) -> Void) {
            guard let task else { complete(false); return }
            let message: URLSessionWebSocketTask.Message = switch frame { case let .text(t): .string(t); case let .binary(d): .data(d) }
            task.send(message) { error in onMain { complete(error == nil) } }
        }

        func close(code: Int) {
            onMain { [self] in
                events = nil; ping?.invalidate(); ping = nil
                task?.cancel(with: URLSessionWebSocketTask.CloseCode(rawValue: code) ?? .goingAway, reason: nil); task = nil
                session?.invalidateAndCancel(); session = nil
            }
        }

        private func finish(code: Int, reason: String) { let deliver = events; close(code: code); deliver?(.closed(code: code, reason: reason)) }

        private func receive() {
            task?.receive { [weak self] result in
                onMain {
                    guard let self, self.events != nil else { return }
                    switch result {
                    case let .success(.string(text)): self.events?(.received(.text(text))); self.receive()
                    case let .success(.data(data)): self.events?(.received(.binary(data))); self.receive()
                    case .success: self.receive()
                    case let .failure(error):
                        let posix = (error as NSError).domain == NSPOSIXErrorDomain && (error as NSError).code == 40
                        let closed = self.task.map { $0.closeCode != .invalid } ?? false
                        let code = closed ? self.task?.closeCode.rawValue ?? 1006 : 1006
                        self.finish(code: code, reason: posix ? "tooLarge" : (self.refusal ?? (closed ? "server" : "network")))
                    }
                }
            }
        }

        func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
            guard events != nil else { return }
            guard let final = webSocketTask.currentRequest?.url, final.scheme.map(schemes.contains) == true, final.host == host else {
                refusal = "redirect"; finish(code: 1008, reason: "redirect"); return
            }
            events?(.opened); receive()
            let timer = Timer(timeInterval: LoomPluginSocketLimits.pingInterval, repeats: true) { [weak self] _ in
                self?.task?.sendPing { if $0 != nil { onMain { self?.finish(code: 1006, reason: "network") } } }
            }
            RunLoop.main.add(timer, forMode: .common)
            ping = timer
        }

        func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
            guard events != nil else { return }
            finish(code: closeCode.rawValue, reason: "server")
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            refusal = "redirect"
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            guard events != nil else { return }
            finish(code: 1006, reason: refusal ?? "network")
        }
    }
}
