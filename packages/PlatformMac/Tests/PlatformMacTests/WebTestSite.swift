import Foundation
import PlatformServices

private final class Load: PlatformObservation {
    private let onCancel: () -> Void
    init(_ onCancel: @escaping () -> Void) { self.onCancel = onCancel }
    func cancel() { onCancel() }
}

final class WebTestSite {
    struct Page {
        var status = 200
        var headers = ["Content-Type": "text/html"]
        var body = ""
        var delay = 0.0
    }

    private let pages: [String: Page]
    private(set) var requested: [String] = [], cancelled: [String] = []

    init(_ pages: [String: Page]) { self.pages = pages }

    func url(_ path: String) -> URL { URL(string: "site://name.ton\(path)")! }

    func load(_ url: URL, _ reply: PlatformReply<Result<PlatformWebResponse, Error>>) -> PlatformObservation? {
        let path = url.path + (url.query.map { "?\($0)" } ?? "")
        requested.append(path)
        guard let page = pages[path] else {
            reply(.failure(URLError(path == "/nowhere" ? .cannotFindHost : .badURL)))
            return nil
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + page.delay) {
            reply(.success(PlatformWebResponse(status: page.status, headers: page.headers, body: Data(page.body.utf8))))
        }
        return Load { [weak self] in self?.cancelled.append(path) }
    }
}
