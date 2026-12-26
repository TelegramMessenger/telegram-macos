#if canImport(FoundationNetworking)
import Foundation
import FoundationNetworking

public enum PortableNetworkSession {
    public static func make(_ configuration: URLSessionConfiguration, handlers: PlatformSessionHandlers) -> URLSession? {
        guard let own = configuration.copy() as? URLSessionConfiguration else { return nil }
        let headers = own.httpAdditionalHeaders ?? [:]
        own.httpAdditionalHeaders = nil
        own.urlCache = nil
        own.urlCredentialStorage = nil
        own.httpCookieStorage = nil
        own.httpShouldSetCookies = false
        own.httpCookieAcceptPolicy = .never
        return GuardedSession(own, headers: headers, rules: SessionRules(handlers))
    }
}

public final class PortableNetwork: PlatformNetwork {
    private let path = UnknownNetwork()

    public init() {}

    public func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation { path.observePath(on: queue, handler) }

    public func session(_ configuration: URLSessionConfiguration, handlers: PlatformSessionHandlers) -> URLSession? { PortableNetworkSession.make(configuration, handlers: handlers) }
}

enum SessionRedirect {
    private static let portableHeaders: Set = ["accept", "accept-encoding", "accept-language", "range", "sec-websocket-protocol", "user-agent"]

    static func next(from source: URL?, _ request: URLRequest) -> URLRequest? {
        guard let source, let target = request.url, allows(source, target) else { return nil }
        if origin(source) == origin(target) { return request }
        guard request.httpBody == nil, request.httpBodyStream == nil else { return nil }
        var request = request
        for name in (request.allHTTPHeaderFields ?? [:]).keys where !portableHeaders.contains(name.lowercased()) {
            request.setValue(nil, forHTTPHeaderField: name)
        }
        return request
    }

    static func allows(_ source: URL, _ target: URL) -> Bool {
        guard let from = origin(source), let to = origin(target) else { return false }
        return to.isSecure || !from.isSecure
    }

    private struct Origin: Equatable {
        let isSecure: Bool
        let host: String
        let port: Int
    }

    private static func origin(_ url: URL) -> Origin? {
        guard let scheme = url.scheme?.lowercased(), ["http", "https", "ws", "wss"].contains(scheme), let host = url.host, !host.isEmpty else { return nil }
        let isSecure = scheme == "https" || scheme == "wss"
        return Origin(isSecure: isSecure, host: host.lowercased(), port: url.port ?? (isSecure ? 443 : 80))
    }
}

private final class GuardedSession: URLSession, @unchecked Sendable {
    private let headers: [AnyHashable: Any]
    private let rules: SessionRules

    init(_ configuration: URLSessionConfiguration, headers: [AnyHashable: Any], rules: SessionRules) {
        (self.headers, self.rules) = (headers, rules)
        super.init(configuration: configuration, delegate: rules, delegateQueue: .main)
    }

    override func dataTask(with url: URL) -> URLSessionDataTask { dataTask(with: URLRequest(url: url)) }

    override func dataTask(with request: URLRequest) -> URLSessionDataTask { limited(super.dataTask(with: prepared(request))) }

    override func webSocketTask(with url: URL) -> URLSessionWebSocketTask { webSocketTask(with: URLRequest(url: url)) }

    override func webSocketTask(with request: URLRequest) -> URLSessionWebSocketTask { limited(super.webSocketTask(with: prepared(request))) }

    private func prepared(_ request: URLRequest) -> URLRequest {
        var request = request
        for case let (name as String, value as String) in headers where request.value(forHTTPHeaderField: name) == nil {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    private func limited<Task: URLSessionTask>(_ task: Task) -> Task {
        rules.start(task, lifetime: configuration.timeoutIntervalForResource)
        return task
    }
}

private final class SessionRules: URLSessionDataDelegate, URLSessionWebSocketDelegate, @unchecked Sendable {
    private struct Visit {
        var error: URLError?
        var hasOpened = false, hasClosed = false, endsWithRedirect = false
        var deadline: DispatchWorkItem?
    }

    private let handlers: PlatformSessionHandlers
    private let lock = NSLock()
    private var visits: [Int: Visit] = [:]

    init(_ handlers: PlatformSessionHandlers) { self.handlers = handlers }

    func isEqual(_ object: Any?) -> Bool { self === object as AnyObject? }
    var hash: Int { ObjectIdentifier(self).hashValue }
    func `self`() -> Self { self }
    func isProxy() -> Bool { false }
    var description: String { "PortableNetworkSession" }

    func start(_ task: URLSessionTask, lifetime: TimeInterval) {
        let deadline = DispatchWorkItem { [weak self, weak task] in
            if let task { self?.stop(task, .timedOut) }
        }
        lock.withLock { visits[task.taskIdentifier] = Visit(deadline: deadline) }
        DispatchQueue.main.asyncAfter(deadline: .now() + lifetime, execute: deadline)
    }

    private func stop(_ task: URLSessionTask, _ code: URLError.Code) {
        let isFirst: Bool = lock.withLock {
            guard let visit = visits[task.taskIdentifier], visit.error == nil else { return false }
            visits[task.taskIdentifier]?.error = URLError(code)
            return true
        }
        if isFirst { task.cancel() }
    }

    private func isRunning(_ task: URLSessionTask) -> Bool {
        lock.withLock { visits[task.taskIdentifier].map { $0.error == nil } ?? false }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard isRunning(task), task.state == .running else { return }
        guard let source = response.url, let next = SessionRedirect.next(from: source, request),
              let answer = handlers.redirect(next), let target = answer.url, SessionRedirect.allows(source, target) else {
            let isAccepted = handlers.respond(response)
            lock.withLock { visits[task.taskIdentifier]?.endsWithRedirect = isAccepted }
            return stop(task, .cancelled)
        }
        completionHandler(answer)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let isAccepted = isRunning(dataTask) && handlers.respond(response)
        completionHandler(isAccepted ? .allow : .cancel)
        if !isAccepted { stop(dataTask, .cancelled) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if isRunning(dataTask), !handlers.receive(data) { stop(dataTask, .cancelled) }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        guard isRunning(webSocketTask), (webSocketTask.response as? HTTPURLResponse)?.statusCode == 101 else { return }
        lock.withLock { visits[webSocketTask.taskIdentifier]?.hasOpened = true }
        handlers.open(webSocketTask.currentRequest)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        close(webSocketTask)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let socket = task as? URLSessionWebSocketTask
        if let socket { close(socket) }
        let visit = lock.withLock { visits.removeValue(forKey: task.taskIdentifier) }
        visit?.deadline?.cancel()
        let isRefused = socket != nil && visit?.hasOpened != true, failure = visit?.endsWithRedirect == true ? nil : visit?.error ?? error
        handlers.complete(failure ?? (isRefused ? URLError(.badServerResponse) : nil))
    }

    private func close(_ task: URLSessionWebSocketTask) {
        guard task.closeCode != .invalid else { return }
        let isFirst: Bool = lock.withLock {
            guard let visit = visits[task.taskIdentifier], visit.hasOpened, !visit.hasClosed else { return false }
            visits[task.taskIdentifier]?.hasClosed = true
            return true
        }
        if isFirst { handlers.close(task.closeCode.rawValue) }
    }
}
#endif
