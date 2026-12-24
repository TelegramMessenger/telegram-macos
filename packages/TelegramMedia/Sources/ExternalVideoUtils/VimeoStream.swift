import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum VimeoStream {
    private static let maximumReplyBytes = 4 << 20
    private static let qualities = [1080, 720, 540, 480, 360, 270]
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration)
    }()

    static func identifier(in url: String) -> String? {
        let last = url.components(separatedBy: "/").last ?? ""
        return !last.isEmpty && last.utf8.allSatisfy({ (48 ... 57).contains($0) }) ? last : nil
    }

    static func request(for identifier: String) -> URLRequest? {
        guard let url = URL(string: "https://player.vimeo.com/video/\(identifier)/config") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://vimeo.com/\(identifier)", forHTTPHeaderField: "Referer")
        return request
    }

    static func best(in reply: Data) -> String? {
        guard reply.count <= maximumReplyBytes, let root = try? JSONSerialization.jsonObject(with: reply) as? [String: Any],
              let thumbs = (root["video"] as? [String: Any])?["thumbs"] as? [String: Any], !thumbs.isEmpty,
              let files = (root["request"] as? [String: Any])?["files"] as? [String: Any], let progressive = files["progressive"] as? [Any] else { return nil }
        let streams = progressive.reduce(into: [Int: String]()) { streams, file in
            guard let file = file as? [String: Any], let url = file["url"] as? String, url.contains(".mp4"),
                  let address = URL(string: url), address.scheme?.lowercased() == "https", address.host?.isEmpty == false else { return }
            streams[Int("\(file["quality"] ?? "")".prefix { $0.isASCII && $0.isNumber }) ?? 0] = url
        }
        return qualities.lazy.compactMap { streams[$0] }.first
    }

    static func load(_ url: String, completion: @escaping (String?) -> Void) {
        let deliver: (String?) -> Void = { stream in DispatchQueue.main.async { completion(stream) } }
        guard let request = identifier(in: url).flatMap(request) else { return deliver(nil) }
        session.dataTask(with: request) { data, response, _ in
            deliver((response as? HTTPURLResponse)?.statusCode == 200 ? data.flatMap(best) : nil)
        }.resume()
    }
}
