import Foundation
import LoomCore

enum LoomPluginNetwork {
    static func url(_ text: String) -> URL? {
        guard text.utf8.count <= 2048, let parts = URLComponents(string: text),
              parts.scheme == "https", let host = parts.host, LoomPluginManifest.domain(host),
              parts.percentEncodedHost == host, parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443, parts.fragment == nil else { return nil }
        return parts.url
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

    private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private var session: URLSession?
        private var body = Data()
        private let limit: Int
        private var complete: ((Result<Data, Error>) -> Void)?
        private var refusal: LoomPluginError?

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
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.urlCredentialStorage = nil
            config.urlCache = nil
            config.connectionProxyDictionary = [:]
            config.timeoutIntervalForRequest = 8
            config.timeoutIntervalForResource = 12
            let session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
            self.session = session
            session.dataTask(with: url).resume()
        }

        func cancel() {
            DispatchQueue.main.async { [weak self] in
                self?.complete = nil
                self?.session?.invalidateAndCancel()
                self?.session = nil
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            guard let response = response as? HTTPURLResponse, (200...299).contains(response.statusCode),
                  response.expectedContentLength <= limit else {
                refusal = .unavailable("Remote response was refused")
                completionHandler(.cancel)
                return
            }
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
            complete = nil
            self.session = nil
            session.finishTasksAndInvalidate()
            if let error = refusal ?? error { done?(.failure(error)) }
            else { done?(.success(body)) }
        }
    }
}
