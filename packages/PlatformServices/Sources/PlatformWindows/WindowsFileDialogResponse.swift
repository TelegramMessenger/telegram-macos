import Foundation
import PlatformServices

public enum WindowsFileDialogResponse: Equatable {
    case chosen([String])
    case cancelled
    case failed

    public func files(for request: WindowsFileDialogRequest) -> PlatformPanelResult<[URL]> {
        switch self {
        case let .chosen(paths):
            let isDirectory = request.options.contains(.pickFolders)
            let urls = paths.compactMap { WindowsFilePath.fileURL(from: $0, isDirectory: isDirectory) }
            guard !urls.isEmpty, urls.count == paths.count else { return .failed }
            guard urls.count == 1 || (request.mode == .open && request.options.contains(.allowMultiSelect)) else { return .failed }
            return .chosen(urls)
        case .cancelled:
            return .cancelled
        case .failed:
            return .failed
        }
    }

    public func file(for request: WindowsFileDialogRequest) -> PlatformPanelResult<URL> {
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
