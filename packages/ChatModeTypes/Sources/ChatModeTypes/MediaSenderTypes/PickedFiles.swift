import Foundation
import Localization
import PlatformServices

public func readableFiles(_ urls: [URL], refused: @escaping (String) -> Void) -> [URL] {
    let readable = urls.filter { url in
        let path = url.followingLinks.path, type = (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType
        return (type == .typeRegular || type == .typeDirectory) && FileManager.default.isReadableFile(atPath: path)
    }
    let names = urls.filter { !readable.contains($0) }.map(\.lastPathComponent)
    if !names.isEmpty { let text = translate(key: "AIAssistant.ChatContents.CouldNotReadFile", [names.prefix(3).joined(separator: ", ") + (names.count > 3 ? ", …" : "")]); DispatchQueue.main.async { refused(text) } }
    return readable
}

public func pickedFiles(_ urls: [URL], movedInto temporary: URL = FileManager.default.temporaryDirectory, refused: @escaping (String) -> Void = { _ in }) -> [URL] {
    let manager = FileManager.default
    return readableFiles(urls, refused: refused).compactMap { url -> URL? in
        guard url.path.contains("/T/TemporaryItems/") else { return url }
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
