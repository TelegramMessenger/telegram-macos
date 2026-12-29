import XCTest
@testable import Localization

final class ComputerTextTests: XCTestCase {
    private let texts = ["Test.Place": "On this Mac", "Test.Place_computer": "On this computer", "Test.Plain": "Close"]

    override func setUpWithError() throws {
        try load(texts)
    }

    override func tearDownWithError() throws {
        try load([:])
    }

    private func load(_ texts: [String: String]) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try PropertyListSerialization.data(fromPropertyList: texts, format: .xml, options: 0).write(to: file)
        XCTAssertNotNil(reloadEnglishCatalog(from: file))
    }

    private func text(_ key: String, _ strings: [String: String], code: String = "fr", second: [String: String]? = nil, computer: Bool = true) -> String? {
        _LocalizedStringFor(key, primary: Language(languageCode: code, customPluralizationCode: nil, strings: strings),
                            secondary: second.map { Language(languageCode: "es", customPluralizationCode: nil, strings: $0) }, returnNilIfMissing: true, namesComputer: computer)
    }

    func testEnglishNamesTheComputer() {
        XCTAssertEqual(text("Test.Place", [:], code: "en"), "On this computer")
        XCTAssertEqual(text("Test.Place", [:]), "On this computer")
        XCTAssertEqual(text("Test.Place", ["Test.Place": "On this Mac"]), "On this computer")
    }

    func testATranslationStaysUntilItHasItsOwnText() {
        XCTAssertEqual(text("Test.Place", ["Test.Place": "Sur ce Mac"]), "Sur ce Mac")
        XCTAssertEqual(text("Test.Place", ["Test.Place": "Sur ce Mac", "Test.Place_computer": ""]), "Sur ce Mac")
        XCTAssertEqual(text("Test.Place", ["Test.Place": "Sur ce Mac", "Test.Place_computer": "Sur cet ordinateur"]), "Sur cet ordinateur")
        XCTAssertEqual(text("Test.Place", [:], second: ["Test.Place": "En este Mac"]), "En este Mac")
        XCTAssertEqual(text("Test.Place", [:], second: ["Test.Place": "En este Mac", "Test.Place_computer": "En este ordenador"]), "En este ordenador")
    }

    func testATranslatedButtonNamesTheFolderAndNotFinder() throws {
        try load(try englishCatalog())
        let german = ["Messages.File.State.Local": "Im Finder anzeigen", "SavedAs.ModalOk": "Gesichert! [Im Finder anzeigen]()", "Gallery.Context.Alert.Downloaded": "Geladen. [Im Finder anzeigen](finder)", "AppDelegate.ShowFolder": "Ordner anzeigen"]
        XCTAssertEqual(text("Messages.File.State.Local", german), "Ordner anzeigen")
        XCTAssertEqual(text("SavedAs.ModalOk", german), "Gesichert! [Ordner anzeigen]()")
        XCTAssertEqual(text("Gallery.Context.Alert.Downloaded", german), "Geladen. [Ordner anzeigen](finder)")
        XCTAssertEqual(text("Messages.File.State.Local", german, computer: false), "Im Finder anzeigen")
        XCTAssertEqual(text("Messages.File.State.Local", ["Messages.File.State.Local": "Im Finder anzeigen"]), "Im Finder anzeigen")
        XCTAssertEqual(text("Messages.File.State.Local", [:], second: german), "Ordner anzeigen")
    }

    func testATranslatedTextNamesTheSiteForTheComputer() throws {
        try load(try englishCatalog())
        for key in ["Chat.Message.Unsupported", "CrashRecovery.FailedDetail", "CrashRecovery.OpenWebsite", "CrashRecovery.WebsiteDetail", "CrashRecovery.WebsiteLink"] {
            let german = [key: "Von macos.telegram.org laden"]
            XCTAssertEqual(text(key, german), "Von desktop.telegram.org laden", key)
            XCTAssertEqual(text(key, german, computer: false), german[key], key)
        }
    }

    func testTheMacKeepsItsTexts() {
        XCTAssertEqual(text("Test.Place", [:], computer: false), "On this Mac")
        XCTAssertEqual(text("Test.Place", ["Test.Place": "Sur ce Mac", "Test.Place_computer": "Sur cet ordinateur"], computer: false), "Sur ce Mac")
    }

    func testOtherTextsStay() {
        XCTAssertEqual(text("Test.Plain", [:]), "Close")
        XCTAssertEqual(text("Test.Plain", ["Test.Plain": "Fermer"]), "Fermer")
        XCTAssertNil(text("Test.Missing", [:]))
    }

    func testATextWithTheWordsAndKeysOfTheMacHasItsOwn() throws {
        let catalog = try englishCatalog(), words = "\\b(Option click|Macs?|macOS|Dock|Finder|Safari|Keychain|Touch ID|App ?Store|System Settings)\\b|iCloud|macos\\.telegram|⌘.*⌃|⌃.*⌘"
        let shownOnlyThere = ["AIAssistant.", "AIFloating.", "AppDelegate.", "AppIcon", "Appearance.CloudTheme.Unsupported", "Appearance.Skin.Version", "Chat.EmptyPeerItem.AssistantPrivacy", "ChatExportHtmlActions.", "ColdStart.ShareExtension.", "CrashRecovery.AppStore", "CrashRecovery.OpenAppStore", "Deprecated.", "Dictator.", "DownloadStart", "LiteMode.Key.liquidGlass.", "LiveLocation", "LocalAgent.", "LocalWebWidget.", "LoomDeveloper.", "MacLocationActions.", "Plugins.Panel.Dock", "Plugins.RequiresNewerMacOS", "RecognizeTextActions.", "ScreenshotActions.", "Star.List.Transaction.AppStore", "Storage.Actions."]
        let named = catalog.filter { $0.value.range(of: words, options: .regularExpression) != nil }.keys
        XCTAssertEqual(named.filter { key in catalog[key + "_computer"] == nil && !shownOnlyThere.contains { key.hasPrefix($0) } }.sorted(), [])
        XCTAssertEqual(named.filter { $0.hasSuffix("_computer") }, [])
    }

    func testEveryOwnTextBelongsToATextOfTheMac() throws {
        let catalog = try englishCatalog()
        let own = catalog.filter { $0.key.hasSuffix("_computer") }
        XCTAssertFalse(own.isEmpty)
        for (key, value) in own {
            let mac = try XCTUnwrap(catalog[String(key.dropLast("_computer".count))], key)
            XCTAssertNotEqual(value, mac, key)
            XCTAssertEqual(value.components(separatedBy: "%").count, mac.components(separatedBy: "%").count, key)
        }
    }
}
