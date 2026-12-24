import Localization
import XCTest

enum EnglishCatalog {
    private static let installed = Result {
        let root = (0..<5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("stars-rules-english-\(UUID().uuidString)")
        let catalog = directory.appendingPathComponent("en-catalog.lproj")
        try FileManager.default.createDirectory(at: catalog, withIntermediateDirectories: true)
        defer { setEnglishCatalogCopyDirectory(nil); try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.copyItem(at: root.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings"), to: catalog.appendingPathComponent("Localizable.strings"))
        setEnglishCatalogCopyDirectory(directory)
        XCTAssertNotEqual(NativeLocalization("UnknownError"), "UnknownError")
    }
    static func install() { XCTAssertNoThrow(try installed.get()) }
}
