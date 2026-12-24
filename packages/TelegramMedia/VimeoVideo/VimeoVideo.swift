import Foundation
#if os(Linux) || os(Windows)
import FoundationNetworking
#endif

public enum VimeoFailure: Error {
    case invalidIdentifier, network, noSuitableStream, removed, restricted, unknown
}

private let vimeoSession: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    return URLSession(configuration: configuration)
}()

public func fetchVimeoStream(_ address: String, completion: @escaping (Result<URL, VimeoFailure>) -> Void) {
    fetchVimeoStream(address, session: vimeoSession, completion: completion)
}

func fetchVimeoStream(_ address: String, session: URLSession, completion: @escaping (Result<URL, VimeoFailure>) -> Void) {
    guard let request = vimeoRequest(address) else {
        return DispatchQueue.main.async { completion(.failure(.invalidIdentifier)) }
    }
    session.dataTask(with: request) { answer, response, error in
        let result = vimeoStream(status: (response as? HTTPURLResponse)?.statusCode, answer: answer ?? Data(), error: error)
        DispatchQueue.main.async { completion(result) }
    }.resume()
}

func vimeoRequest(_ address: String) -> URLRequest? {
    guard let identifier = address.components(separatedBy: "/").last, !identifier.isEmpty,
          identifier.unicodeScalars.allSatisfy(CharacterSet.decimalDigits.contains),
          let url = URL(string: "https://player.vimeo.com/video/\(identifier)/config") else { return nil }
    var request = URLRequest(url: url)
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("https://vimeo.com/\(identifier)", forHTTPHeaderField: "Referer")
    return request
}

let maximumVimeoAnswer = 1 << 20

func vimeoStream(status: Int?, answer: Data, error: Error?) -> Result<URL, VimeoFailure> {
    switch status {
    case nil, 200: break
    case 403: return .failure(.restricted)
    case 404: return .failure(.removed)
    default: return .failure(.unknown)
    }
    guard answer.count <= maximumVimeoAnswer else { return .failure(.unknown) }
    if let error { return .failure((error as NSError).domain == NSURLErrorDomain ? .network : .unknown) }
    guard let json = try? JSONSerialization.jsonObject(with: answer) else { return .failure(.invalidIdentifier) }
    func object(_ value: Any?, _ key: String) -> Any? { (value as? [String: Any])?[key] }
    guard let thumbnails = object(object(json, "video"), "thumbs") as? [String: Any], !thumbnails.isEmpty else { return .failure(.restricted) }
    var streams: [Int: URL] = [:]
    for file in object(object(object(json, "request"), "files"), "progressive") as? [Any] ?? [] {
        guard let link = object(file, "url") as? String, link.contains(".mp4") else { continue }
        let quality = object(file, "quality")
        guard let height = (quality as? String).map({ NSString(string: $0).integerValue }) ?? (quality as? NSNumber)?.intValue else { continue }
        streams[height] = URL(string: link)
    }
    let best = [1080, 720, 540, 480, 360, 270].lazy.compactMap { streams[$0] }.first
    return best.map(Result.success) ?? .failure(.noSuitableStream)
}
