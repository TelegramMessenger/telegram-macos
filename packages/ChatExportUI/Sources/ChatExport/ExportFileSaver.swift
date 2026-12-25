import ExportArchive
import Foundation
import Postbox

package final class ExportFileSaver {
    package private(set) var error: Error?

    package init() {}

    package func check() throws {
        if let error { throw error }
    }

    package func save(_ data: MediaResourceData, as name: ChatExportName, in directory: URL) -> URL? {
        let url = name.availableURL(in: directory), isFirst = error == nil
        if save(data, to: url) { return url }
        guard isFirst, (error as? CocoaError)?.code == .fileWriteUnknown else { return nil }
        error = nil
        let neutral = name.neutral.availableURL(in: directory)
        return save(data, to: neutral) ? neutral : nil
    }

    package func save(_ data: MediaResourceData, to destination: URL) -> Bool {
        if FileManager.default.fileExists(atPath: destination.path) || data.export(to: destination.path) { return true }
        guard error == nil, let size = MediaBoxContent.contentSize(path: data.storagePath) else { return false }
        let isFull = EncryptedWebExport.availableCapacity(destination.deletingLastPathComponent()).map { $0 < size } ?? false
        error = CocoaError(isFull ? .fileWriteOutOfSpace : .fileWriteUnknown, userInfo: [NSFilePathErrorKey: destination.path])
        return false
    }
}
