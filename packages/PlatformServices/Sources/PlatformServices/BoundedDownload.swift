import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

package final class BoundedDownload {
    private let limit: Int, lock = NSLock()
    private var session: URLSession?, body: Data?, completion: ((Data?) -> Void)?

    package init?(limit: Int, timeout: TimeInterval, headers: [String: String] = [:],
                  open: (URLSessionConfiguration, PlatformSessionHandlers) -> URLSession? = { Platform.current.network.session($0, handlers: $1) }) {
        self.limit = limit
        let configuration = URLSessionConfiguration.ephemeral
        (configuration.urlCache, configuration.httpCookieStorage, configuration.httpShouldSetCookies, configuration.urlCredentialStorage) = (nil, nil, false, nil)
        (configuration.httpAdditionalHeaders, configuration.timeoutIntervalForResource) = (headers, timeout)
        var handlers = PlatformSessionHandlers()
        handlers.respond = { [weak self] in self?.accepts($0) ?? false }
        handlers.receive = { [weak self] in self?.receive($0) ?? false }
        handlers.complete = { [weak self] in self?.end($0) }
        session = open(configuration, handlers)
        if session == nil { return nil }
    }

    deinit { session?.invalidateAndCancel() }

    package func load(_ request: URLRequest, _ completion: @escaping (Data?) -> Void) -> PlatformObservation {
        lock.withLock { (body, self.completion) = (nil, completion) }
        let task = session?.dataTask(with: request)
        task?.resume()
        return PlatformBlockObservation { withExtendedLifetime(self) { task?.cancel() } }
    }

    private func accepts(_ response: URLResponse) -> Bool {
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength <= limit else { return false }
        lock.withLock { body = Data() }
        return true
    }

    private func receive(_ data: Data) -> Bool {
        lock.withLock {
            guard let count = body?.count, data.count <= limit - count else {
                body = nil
                return false
            }
            body?.append(data)
            return true
        }
    }

    private func end(_ error: Error?) {
        let (body, completion) = lock.withLock {
            defer { (self.body, self.completion) = (nil, nil) }
            return (self.body, self.completion)
        }
        completion?(error == nil ? body : nil)
    }
}
