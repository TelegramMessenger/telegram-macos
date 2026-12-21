import Foundation
import LoomCore

enum LoomPluginNetwork {
    static func validatedURL(_ text: String, scheme: String, maxBytes: Int = 2048) -> URL? {
        guard text.utf8.count <= maxBytes, let parts = URLComponents(string: text),
              parts.scheme == scheme, let host = parts.host, LoomPluginManifest.domain(host),
              parts.percentEncodedHost == host, parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443, parts.fragment == nil else { return nil }
        return parts.url
    }

    static func url(_ text: String) -> URL? { validatedURL(text, scheme: "https") }

    static func ephemeralSessionConfiguration(requestTimeout: TimeInterval, resourceTimeout: TimeInterval) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = resourceTimeout
        return config
    }

    static func fetch(_ url: URL, _ call: LoomCall) {
        let request = Transfer(call)
        request.start(url)
        call.onCancel { [weak request] in request?.cancel() }
    }

    static func download(_ url: URL, limit: Int, complete: @escaping (Result<Data, Error>) -> Void) -> () -> Void {
        let transfer = Transfer(limit: limit, complete: complete)
        transfer.start(url)
        return { [weak transfer] in transfer?.cancel() }
    }

    static func download(_ url: URL, limit: Int, timeout: TimeInterval, follows: @escaping (URL) -> Bool,
                         complete: @escaping (Result<Data, Error>) -> Void) -> () -> Void {
        let transfer = Transfer(limit: limit, complete: complete)
        transfer.follows = follows
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpShouldHandleCookies = false
        transfer.start(request, timeout: timeout)
        return { [weak transfer] in transfer?.cancel() }
    }

    static func send(_ request: URLRequest, limit: Int, timeout: TimeInterval, complete: @escaping (Result<(Int, Data), Error>) -> Void) -> () -> Void {
        let transfer = Transfer(limit: limit) { _ in }
        transfer.statusComplete = complete
        transfer.start(request, timeout: timeout)
        return { [weak transfer] in transfer?.cancel() }
    }

    private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private var session: URLSession?
        private var body = Data()
        private let limit: Int
        private var complete: ((Result<Data, Error>) -> Void)?
        private var refusal: LoomPluginError?
        private var status = 0
        private var redirects = 0
        var statusComplete: ((Result<(Int, Data), Error>) -> Void)?
        var follows: ((URL) -> Bool)?

        convenience init(_ call: LoomCall) {
            self.init(limit: 128 * 1024) { result in
                switch result {
                case let .success(data):
                    guard let text = String(data: data, encoding: .utf8) else { call.fail(.string("invalidText")); return }
                    call.reply(.string(text))
                case let .failure(error): call.fail(.string(error.localizedDescription))
                }
            }
        }

        init(limit: Int, complete: @escaping (Result<Data, Error>) -> Void) {
            self.limit = limit
            self.complete = complete
        }

        func start(_ url: URL) {
            start(URLRequest(url: url), timeout: nil)
        }

        func start(_ request: URLRequest, timeout: TimeInterval?) {
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.urlCredentialStorage = nil
            config.urlCache = nil
            config.connectionProxyDictionary = [:]
            config.timeoutIntervalForRequest = timeout ?? 8
            config.timeoutIntervalForResource = timeout ?? 12
            let session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
            self.session = session
            session.dataTask(with: request).resume()
        }

        func cancel() {
            DispatchQueue.main.async { [weak self] in
                self?.complete = nil; self?.statusComplete = nil; self?.session?.invalidateAndCancel(); self?.session = nil
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            guard let follows, let next = request.url, redirects < 5, follows(next) else {
                completionHandler(nil)
                return
            }
            redirects += 1
            var followed = URLRequest(url: next, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: request.timeoutInterval)
            followed.httpShouldHandleCookies = false
            completionHandler(followed)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            guard let response = response as? HTTPURLResponse,
                  (200...299).contains(response.statusCode) || (statusComplete != nil && (400...599).contains(response.statusCode)),
                  response.expectedContentLength <= limit else {
                refusal = .unavailable("Remote response was refused")
                completionHandler(.cancel)
                return
            }
            status = response.statusCode
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard data.count <= limit - body.count else {
                refusal = .budget("Remote response exceeds its byte limit")
                dataTask.cancel()
                return
            }
            body.append(data)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            let done = complete
            let doneWithStatus = statusComplete
            complete = nil
            statusComplete = nil
            self.session = nil
            session.finishTasksAndInvalidate()
            if let doneWithStatus {
                if let error = refusal ?? error { doneWithStatus(.failure(error)) }
                else { doneWithStatus(.success((status, body))) }
                return
            }
            if let error = refusal ?? error { done?(.failure(error)) }
            else { done?(.success(body)) }
        }
    }
}
