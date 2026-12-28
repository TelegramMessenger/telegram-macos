import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PlatformServices

open class SessionNetwork: PlatformNetwork {
    public private(set) var handlers: [PlatformSessionHandlers] = []
    public private(set) var configurations: [URLSessionConfiguration] = []

    public init() {}

    public func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
        Platform.headless().network.observePath(on: queue, handler)
    }

    open func session(_ configuration: URLSessionConfiguration, handlers: PlatformSessionHandlers) -> URLSession? {
        self.handlers.append(handlers)
        configurations.append(configuration)
        return URLSession(configuration: configuration, delegate: Delegate(handlers), delegateQueue: .main)
    }

    private final class Delegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let handlers: PlatformSessionHandlers

        init(_ handlers: PlatformSessionHandlers) { self.handlers = handlers }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(handlers.redirect(request))
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            completionHandler(handlers.respond(response) ? .allow : .cancel)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            if !handlers.receive(data) { dataTask.cancel() }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) { handlers.complete(error) }
    }
}
