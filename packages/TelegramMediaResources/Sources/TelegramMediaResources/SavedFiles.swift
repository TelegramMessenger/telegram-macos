import Foundation
import PlatformServices
import Postbox

public func fileNameDateFormatter(_ format: String) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = format
    return formatter
}

public func savedFileDate(_ date: Date = Date()) -> String { fileNameDateFormatter("yyyy-MM-dd HH.mm.ss").string(from: date) }

public struct SaveMediaDestination {
    private let url: URL
    private let attributes: NSDictionary?

    public init(url: URL) throws {
        self.url = url
        self.attributes = try SaveMediaDestination.attributes(at: url)
    }

    private static func attributes(at url: URL) throws -> NSDictionary? {
        do {
            return try FileManager.default.attributesOfItem(atPath: url.path) as NSDictionary
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return nil
        }
    }

    public func copy(from path: String) throws {
        let files = Platform.current.regularFiles
        try files.withStagedFile(for: self.url) { staged in
            try MediaBoxContent.copyItem(atPath: path, toPath: staged.path)
            guard self.attributes == (try SaveMediaDestination.attributes(at: self.url)) else {
                throw CocoaError(.fileWriteFileExists)
            }
            if self.attributes != nil {
                try files.replaceItem(at: self.url, with: staged)
            } else {
                try files.moveFile(staged.path, toUnused: self.url.path)
            }
        }
        Platform.current.workspace.markDownloaded(self.url)
    }
}
