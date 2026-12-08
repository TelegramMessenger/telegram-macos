import XCTest
@testable import Localization

final class EnglishCatalogTests: XCTestCase {
    func testShareExtensionResolvesItsContainingApp() {
        let appex = URL(fileURLWithPath: "/Applications/Telegram.app/Contents/PlugIns/TelegramShare.appex")
        XCTAssertEqual(containingAppBundleURL(of: appex)?.path, "/Applications/Telegram.app")
    }

    func testAppAndLooseExtensionHaveNoContainingApp() {
        XCTAssertNil(containingAppBundleURL(of: URL(fileURLWithPath: "/Applications/Telegram.app")))
        XCTAssertNil(containingAppBundleURL(of: URL(fileURLWithPath: "/tmp/TelegramShare.appex")))
    }

    #if DEBUG
    func testCheckoutEditReloadsTheEnglishTableAndResolvesNewKeys() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("Localizable.strings")
        addTeardownBlock {
            try? Self.write([("Live.Reset", "Live.Reset")], to: file)
            _ = reloadEnglishCatalog(from: file)
            try? FileManager.default.removeItem(at: folder)
        }
        let titleHash: UInt64 = 0xF80B4710119E4702
        let addedHash: UInt64 = 0x7D02D8F7E8C56318
        let english = TelegramLocalization(primaryLanguage: Language(languageCode: "en", customPluralizationCode: nil, strings: ["Live.Title": "Server"]), secondaryLanguage: nil, localizedName: "English")
        let french = TelegramLocalization(primaryLanguage: Language(languageCode: "fr", customPluralizationCode: nil, strings: ["Live.Title": "Titre"]), secondaryLanguage: nil, localizedName: "French")

        try Self.write([("Live.Title", "Before")], to: file)
        XCTAssertEqual(reloadEnglishCatalog(from: file), ["Live.Title": "Before"])
        XCTAssertEqual(translate(key: "Live.Title", hash: titleHash, [], language: english), "Before")
        XCTAssertEqual(translate(key: "Live.Added", hash: addedHash, ["new"], language: english), "Live.Added")

        try Self.write([("Live.Title", "After"), ("Live.Added", "Added %@")], to: file)
        XCTAssertEqual(reloadEnglishCatalog(from: file), ["Live.Title": "After", "Live.Added": "Added %@"])
        XCTAssertEqual(translate(key: "Live.Title", hash: titleHash, [], language: english), "After")
        XCTAssertEqual(translate(key: "Live.Title", hash: nil, [], language: english), "After")
        XCTAssertEqual(translate(key: "Live.Added", hash: addedHash, ["new"], language: english), "Added new")
        XCTAssertEqual(translate(key: "Live.Title", hash: titleHash, [], language: french), "Titre")
        XCTAssertEqual(translate(key: "Live.Added", hash: addedHash, ["neuf"], language: french), "Added neuf")
        XCTAssertEqual(NativeLocalization("Live.Added"), "Added %@")

        try Data("\"Live.Title\" = ".utf8).write(to: file)
        XCTAssertNil(reloadEnglishCatalog(from: file))
        XCTAssertEqual(translate(key: "Live.Title", hash: titleHash, [], language: english), "After")
    }

    private static func write(_ entries: [(String, String)], to file: URL) throws {
        let text = entries.map { "\"\($0.0)\" = \"\($0.1)\";" }.joined(separator: "\n")
        try XCTUnwrap(text.data(using: .utf16)).write(to: file, options: .atomic)
    }
    #endif
}
