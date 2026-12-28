import Foundation
import Localization
import PlatformServices

public func readableFiles(_ urls: [URL], refused: @escaping (String) -> Void) -> [URL] {
    var empty: [URL] = [], unreadable: [URL] = []
    let readable = urls.filter { url in
        let path = url.followingLinks.path, found = try? FileManager.default.attributesOfItem(atPath: path), type = found?[.type] as? FileAttributeType
        if type != .typeRegular && type != .typeDirectory || !FileManager.default.isReadableFile(atPath: path) { unreadable.append(url) } else if type == .typeRegular && found?[.size] as? Int == 0 { empty.append(url) } else { return true }; return false
    }
    for (key, files) in [("AIAssistant.ChatContents.CouldNotReadFile", unreadable), ("Chat.Send.EmptyFile", empty)] where !files.isEmpty { let text = translate(key: key, [files.prefix(3).map(\.lastPathComponent).joined(separator: ", ") + (files.count > 3 ? ", …" : "")]); DispatchQueue.main.async { refused(text) } }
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
