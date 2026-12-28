import Foundation
#if os(Linux) || os(Android) || os(Windows)
import FoundationNetworking
#endif
import PlatformServices

public enum UpdateFeed {
    public static let maximumSize = 8 << 20
    private static let marker = Data("<!-- sparkle-signatures:\n".utf8)

    public static func signedContent(_ data: Data) -> (content: Data, signature: String)? {
        guard data.count <= maximumSize, let range = data.range(of: marker, options: .backwards),
              let trailer = String(data: data[range.upperBound...], encoding: .utf8) else { return nil }
        let lines = trailer.components(separatedBy: "\n"), length = range.lowerBound - data.startIndex
        guard lines.count == 4, lines[0].hasPrefix("edSignature: "), lines[1].hasPrefix("length: "), lines[2] == "-->", lines[3].isEmpty,
              Int(lines[1].dropFirst("length: ".count)) == length else { return nil }
        return (Data(data.prefix(length)), String(lines[0].dropFirst("edSignature: ".count)))
    }

    public static func read(_ url: URL) throws -> Data {
        guard let file = Platform.current.regularFiles.readFile(url, maximumBytes: maximumSize) else { throw UpdateDownload.Failure.unreadable }
        return Data(file.bytes)
    }

    public static func plainText(_ notes: String) -> String {
        var text = notes.replacingOccurrences(of: "<br\\s*/?>|</p>|</li>|</div>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities: [(String, String)] = [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&nbsp;", " "), ("&amp;", "&")]
        for (entity, value) in entities {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        while let range = text.range(of: "   ") {
            text = text.replacingOccurrences(of: "   ", with: "  ", options: [], range: range)
        }
        text = text.replacingOccurrences(of: "•", with: "\n•")
        while text.first == "\n" {
            text.removeFirst()
        }
        return text.replacingOccurrences(of: "\t", with: "  ")
    }
}

public final class UpdateDownload {
    public enum Failure: LocalizedError, Equatable {
        case refused, unavailable, unreadable
        case tooLarge(Int64)

        public var errorDescription: String? {
            switch self {
            case .refused: return "Downloading the update failed"
            case .unavailable: return "Networking is unavailable"
            case .unreadable: return "The update feed is not a regular file of the allowed size"
            case let .tooLarge(limit): return "The update exceeds the \(limit >> 20) MiB size limit"
            }
        }
    }

    private var session: URLSession?
    private var completion: ((Error?) -> Void)?

    public static func feed(_ request: URLRequest, network: PlatformNetwork = Platform.current.network, completion: @escaping (Result<Data, Error>) -> Void) -> UpdateDownload {
        var data = Data()
        return UpdateDownload(request, limit: Int64(UpdateFeed.maximumSize), network: network, receive: { data.append($0) }) { error in
            completion(error.map { .failure($0) } ?? .success(data))
        }
    }

    public init(_ request: URLRequest, from start: Int64 = 0, limit: Int64, network: PlatformNetwork = Platform.current.network, restart: @escaping () -> Void = {}, receive: @escaping (Data) -> Void, completion: @escaping (Error?) -> Void) {
        self.completion = completion
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        var request = request, received = start, handlers = PlatformSessionHandlers()
        if start > 0 { request.setValue("bytes=\(start)-", forHTTPHeaderField: "Range") }
        handlers.redirect = { $0.url?.scheme == "https" ? $0 : nil }
        handlers.respond = { response in
            let answer = response as? HTTPURLResponse
            let continues = start > 0 && answer?.statusCode == 206 && answer?.value(forHTTPHeaderField: "Content-Range")?.hasPrefix("bytes \(start)-") == true
            if !continues { received = 0 }
            let isAccepted = continues || answer?.statusCode == 200, fits = response.expectedContentLength <= limit - received
            if !isAccepted { self.finish(Failure.refused) } else if !fits { self.finish(Failure.tooLarge(limit)) }
            if isAccepted, fits, !continues { restart() }
            return isAccepted && fits
        }
        handlers.receive = { data in
            guard self.completion != nil else { return false }
            received += Int64(data.count)
            guard received <= limit else {
                self.finish(Failure.tooLarge(limit))
                return false
            }
            receive(data)
            return true
        }
        handlers.complete = { self.finish($0) }
        guard let session = network.session(configuration, handlers: handlers) else {
            DispatchQueue.main.async { self.finish(Failure.unavailable) }
            return
        }
        self.session = session
        session.dataTask(with: request).resume()
    }

    public func cancel() {
        completion = nil
        session?.invalidateAndCancel()
        session = nil
    }

    private func finish(_ error: Error?) {
        let completion = self.completion
        cancel()
        completion?(error)
    }
}
