import Foundation
import PlatformServices

public enum ModelPreviewFiles {
    public static func preparedURL(sourcePath: String, fileName: String?, fileExtension: String, key: String) throws -> URL {
        if sourcePath.pathWithSingleSlashes.pathExtension.lowercased() == fileExtension.lowercased() {
            return URL(fileURLWithPath: sourcePath)
        }
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("model-preview", isDirectory: true).appendingPathComponent(sanitize(key), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)

        let name = sanitize(fileName?.pathWithSingleSlashes.deletingPathExtension ?? "")
        let destination = directory.appendingPathComponent(["", ".", ".."].contains(name) ? "model" : name).appendingPathExtension(fileExtension)

        let manager = FileManager.default
        try? manager.removeItem(at: destination)
        do { try manager.createSymbolicLink(atPath: destination.path, withDestinationPath: sourcePath) }
        catch { try manager.copyItem(atPath: sourcePath, toPath: destination.path) }
        return destination
    }

    static func sanitize(_ value: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>\0")
        return value.components(separatedBy: forbidden).joined(separator: "_")
    }
}
