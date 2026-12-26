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
            return .validatedFiles(paths, allowsMultiple: request.mode == .open && request.options.contains(.allowMultiSelect)) { WindowsFilePath.fileURL(from: $0, isDirectory: isDirectory) }
        case .cancelled:
            return .cancelled
        case .failed:
            return .failed
        }
    }

    public func file(for request: WindowsFileDialogRequest) -> PlatformPanelResult<URL> {
        files(for: request).singleFile
    }
}
