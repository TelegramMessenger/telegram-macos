import Foundation
import PlatformServices

public enum ModelPreviewFormat {
    public static func fileExtension(fileName: String?, mimeType: String?) -> String? {
        if let ext = fileName?.pathWithSingleSlashes.pathExtension.lowercased(), !ext.isEmpty {
            return ModelPreviewRules.ask(62, ext.utf8) == [1] ? ext : nil
        }
        guard let mimeType else { return nil }
        return ModelPreviewRules.ask(63, mimeType.lowercased().utf8).map { String(decoding: $0, as: UTF8.self) }
    }

    public static func canPreview(fileName: String?, mimeType: String?) -> Bool {
        return fileExtension(fileName: fileName, mimeType: mimeType) != nil
    }
}
