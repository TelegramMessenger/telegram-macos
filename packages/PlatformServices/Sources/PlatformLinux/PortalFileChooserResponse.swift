import Foundation
import PlatformServices

public struct PortalFileChooserResponse: Equatable {
    public let code: UInt32
    public let uris: [String]

    public init(code: UInt32, uris: [String]) {
        self.code = code
        self.uris = uris
    }

    public func files(for request: PortalFileChooserRequest) -> PlatformPanelResult<[URL]> {
        switch code {
        case 0:
            let directory = request.options["directory"] == .flag(true)
            let urls = uris.compactMap { Self.fileURL($0, isDirectory: directory) }
            guard !urls.isEmpty, urls.count == uris.count else { return .failed }
            guard urls.count == 1 || request.options["multiple"] == .flag(true) else { return .failed }
            return .chosen(urls)
        case 1, 2:
            return .cancelled
        default:
            return .failed
        }
    }

    public func file(for request: PortalFileChooserRequest) -> PlatformPanelResult<URL> {
        switch files(for: request) {
        case let .chosen(urls):
            return urls.count == 1 ? .chosen(urls[0]) : .failed
        case .cancelled:
            return .cancelled
        case .failed:
            return .failed
        }
    }

    private static func fileURL(_ uri: String, isDirectory: Bool) -> URL? {
        let scheme = "file://"
        guard uri.lowercased().hasPrefix(scheme), !uri.contains("?"), !uri.contains("#") else { return nil }
        let rest = uri.dropFirst(scheme.count)
        guard let slash = rest.firstIndex(of: "/"), ["", "localhost"].contains(rest[..<slash].lowercased()),
              let path = String(rest[slash...]).removingPercentEncoding, !path.contains("\0") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: isDirectory)
    }
}
