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
            return .validatedFiles(uris, allowsMultiple: request.options["multiple"] == .flag(true)) { DesktopFileURI.fileURL($0, isDirectory: directory) }
        case 1, 2:
            return .cancelled
        default:
            return .failed
        }
    }

    public func file(for request: PortalFileChooserRequest) -> PlatformPanelResult<URL> {
        files(for: request).singleFile
    }
}
