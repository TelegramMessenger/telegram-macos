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
            let urls = uris.compactMap { DesktopFileURI.fileURL($0, isDirectory: directory) }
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
}
