import Foundation
import Localization

enum EnglishCatalog {
    private static let installed: Void = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("agent-accessibility-english-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("en-catalog.lproj"), withDestinationURL: root.appendingPathComponent("Telegram-Mac/en.lproj"))
        setEnglishCatalogCopyDirectory(directory)
    }()

    static func install() {
        _ = installed
    }
}
