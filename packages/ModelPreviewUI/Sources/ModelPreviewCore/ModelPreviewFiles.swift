import Foundation
import PlatformServices

public enum ModelPreviewFiles {

    public static func preparedURL(sourcePath: String, fileName: String?, fileExtension: String, key: String) throws -> URL {
        if sourcePath.pathWithSingleSlashes.pathExtension.lowercased() == fileExtension.lowercased() {
            return URL(fileURLWithPath: sourcePath)
        }
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("model-preview", isDirectory: true).appendingPathComponent(sanitize(key), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)

        var name = sanitize(fileName?.pathWithSingleSlashes.deletingPathExtension ?? "model")
        if name.isEmpty || name == "." || name == ".." {
            name = "model"
        }
        let destination = directory.appendingPathComponent(name).appendingPathExtension(fileExtension)

        let manager = FileManager.default
        if (try? manager.destinationOfSymbolicLink(atPath: destination.path)) == sourcePath {
            return destination
        }
        try? manager.removeItem(at: destination)
        try manager.createSymbolicLink(atPath: destination.path, withDestinationPath: sourcePath)
        return destination
    }

    static func sanitize(_ value: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>\0")
        return value.components(separatedBy: forbidden).joined(separator: "_")
    }
}
