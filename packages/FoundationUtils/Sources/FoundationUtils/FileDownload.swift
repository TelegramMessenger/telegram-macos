import Foundation
#if os(Linux) || os(Android) || os(Windows)
import FoundationNetworking
#endif

public enum FileDownload {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 10
        return URLSession(configuration: configuration)
    }()

    @discardableResult
    public static func getFileSize(url: String, completion: @escaping (Int64?) -> Void) -> URLSessionDataTask? {
        return getFileSize(url: url, session: session, completion: completion)
    }

    static func getFileSize(url: String, session: URLSession, completion: @escaping (Int64?) -> Void) -> URLSessionDataTask? {
        guard let address = URL(string: url), let scheme = address.scheme?.lowercased(),
              scheme == "https" || scheme == "http", address.host?.isEmpty == false,
              address.user == nil, address.password == nil else {
            completion(nil)
            return nil
        }
        var request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.httpMethod = "HEAD"
        request.httpShouldHandleCookies = false
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let task = session.dataTask(with: request) { _, response, error in
            completion(error == nil ? size(response as? HTTPURLResponse) : nil)
        }
        task.resume()
        return task
    }

    static func size(_ response: HTTPURLResponse?) -> Int64? {
        guard let response, response.statusCode == 200,
              response.value(forHTTPHeaderField: "Content-Range") == nil,
              response.value(forHTTPHeaderField: "Transfer-Encoding") == nil,
              (response.value(forHTTPHeaderField: "Content-Encoding") ?? "identity").lowercased() == "identity",
              let length = response.value(forHTTPHeaderField: "Content-Length")?.trimmingCharacters(in: .whitespaces),
              length.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int64(length)
    }
}
