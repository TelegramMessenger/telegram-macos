#if canImport(FoundationNetworking)
import Foundation
import FoundationNetworking

public final class PlatformSession: PlatformNetwork {
    private let unknown = UnknownNetwork()

    public init() {}

    public func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation { unknown.observePath(on: queue, handler) }

    public func session(_ configuration: URLSessionConfiguration, handlers: PlatformSessionHandlers) -> URLSession? { Self.make(configuration, handlers: handlers) }

    public static func make(_ configuration: URLSessionConfiguration, handlers: PlatformSessionHandlers) -> URLSession {
        URLSession(configuration: configuration, delegate: SessionDelegate(handlers), delegateQueue: .main)
    }
}

private final class SessionDelegate: URLSessionDataDelegate, URLSessionWebSocketDelegate, @unchecked Sendable {
    private let handlers: PlatformSessionHandlers
    private var refused: Set<Int> = []

    init(_ handlers: PlatformSessionHandlers) { self.handlers = handlers }

    func isEqual(_ object: Any?) -> Bool { self === object as AnyObject? }
    var hash: Int { ObjectIdentifier(self).hashValue }
    func `self`() -> Self { self }
    func isProxy() -> Bool { false }
    var description: String { "PlatformSession" }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(handlers.redirect(request))
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let isAccepted = handlers.respond(response)
        if !isAccepted { refuse(dataTask) }
        completionHandler(isAccepted ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if !refused.contains(dataTask.taskIdentifier), !handlers.receive(data) { refuse(dataTask) }
    }

    private func refuse(_ task: URLSessionDataTask) {
        refused.insert(task.taskIdentifier)
        task.cancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let isRefused = refused.remove(task.taskIdentifier) != nil
        handlers.complete(error ?? (isRefused ? URLError(.cancelled) : nil))
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        handlers.open(webSocketTask.currentRequest)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        handlers.close(closeCode.rawValue)
    }
}
#endif
