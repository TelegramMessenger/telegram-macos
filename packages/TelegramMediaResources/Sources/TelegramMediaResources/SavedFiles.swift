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
        let manager = FileManager.default
        let directory = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: self.url, create: true)
        defer {
            try? manager.removeItem(at: directory)
        }
        let temporary = directory.appendingPathComponent(self.url.lastPathComponent)
        try MediaBoxContent.copyItem(atPath: path, toPath: temporary.path)
        guard self.attributes == (try SaveMediaDestination.attributes(at: self.url)) else {
            throw CocoaError(.fileWriteFileExists)
        }
        if self.attributes != nil {
            try Platform.current.regularFiles.replaceItem(at: self.url, with: temporary)
        } else {
            try Platform.current.regularFiles.moveFile(temporary.path, toUnused: self.url.path)
        }
        Platform.current.workspace.markDownloaded(self.url)
    }
}
