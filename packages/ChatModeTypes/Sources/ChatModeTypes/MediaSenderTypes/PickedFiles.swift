import Foundation

public func pickedFiles(_ urls: [URL], movedInto temporary: URL = FileManager.default.temporaryDirectory) -> [URL] {
    let manager = FileManager.default
    return urls.compactMap { url -> URL? in
        guard url.path.contains("/T/TemporaryItems/") else { return manager.fileExists(atPath: url.path) ? url : nil }
        let folder = temporary.appendingPathComponent(UUID().uuidString)
        let file = folder.appendingPathComponent(url.lastPathComponent)
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try manager.moveItem(at: url, to: file)
            return file
        } catch {
            try? manager.removeItem(at: folder)
            return nil
        }
    }
}
