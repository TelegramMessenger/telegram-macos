import Foundation
import Network
import PlatformServices

final class MacNetwork: PlatformNetwork {
    func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
        guard #available(macOS 10.15, *) else {
            queue.async { handler(.unknown) }
            return PlatformBlockObservation {}
        }
        let monitor = nw_path_monitor_create()
        nw_path_monitor_set_update_handler(monitor) { path in
            handler(PlatformNetworkPath(isConnected: nw_path_get_status(path) == nw_path_status_satisfied,
                                        isMetered: nw_path_is_expensive(path) || nw_path_is_constrained(path)))
        }
        nw_path_monitor_set_queue(monitor, queue)
        nw_path_monitor_start(monitor)
        return PlatformBlockObservation { nw_path_monitor_cancel(monitor) }
    }

    func session(_ configuration: URLSessionConfiguration, handlers: PlatformSessionHandlers) -> URLSession? {
        URLSession(configuration: configuration, delegate: MacSessionDelegate(handlers), delegateQueue: .main)
    }
}

private final class MacSessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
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

@available(macOS 10.15, *)
extension MacSessionDelegate: URLSessionWebSocketDelegate {
    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        handlers.open(webSocketTask.currentRequest)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        handlers.close(closeCode.rawValue)
    }
}
