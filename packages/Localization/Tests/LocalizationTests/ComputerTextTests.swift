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

    func testTheMacKeepsItsTexts() {
        XCTAssertEqual(text("Test.Place", [:], computer: false), "On this Mac")
        XCTAssertEqual(text("Test.Place", ["Test.Place": "Sur ce Mac", "Test.Place_computer": "Sur cet ordinateur"], computer: false), "Sur ce Mac")
    }

    func testOtherTextsStay() {
        XCTAssertEqual(text("Test.Plain", [:]), "Close")
        XCTAssertEqual(text("Test.Plain", ["Test.Plain": "Fermer"]), "Fermer")
        XCTAssertNil(text("Test.Missing", [:]))
    }

    private func english() throws -> [String: String] {
        let root = (0 ..< 5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let data = try Data(contentsOf: root.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings"))
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: String])
    }

    func testATextWithTheKeysOfTheMacHasItsOwn() throws {
        let catalog = try english(), keys = "\\bOption click\\b|⌘.*⌃|⌃.*⌘"
        let named = catalog.filter { $0.value.range(of: keys, options: .regularExpression) != nil }.keys
        XCTAssertEqual(named.filter { catalog[$0 + "_computer"] == nil }, [])
        XCTAssertEqual(named.filter { $0.hasSuffix("_computer") }, [])
    }

    func testEveryOwnTextBelongsToATextOfTheMac() throws {
        let catalog = try english()
        let own = catalog.filter { $0.key.hasSuffix("_computer") }
        XCTAssertFalse(own.isEmpty)
        for (key, value) in catalog where value.range(of: "show in finder", options: .caseInsensitive) != nil {
            XCTAssertNotNil(own[key + "_computer"], key)
        }
        for (key, value) in own {
            let mac = try XCTUnwrap(catalog[String(key.dropLast("_computer".count))], key)
            XCTAssertNotEqual(value, mac, key)
            XCTAssertEqual(value.components(separatedBy: "%").count, mac.components(separatedBy: "%").count, key)
            XCTAssertNil(value.range(of: "\\b(Mac|macOS|Dock|Finder|Safari|System Settings)\\b", options: .regularExpression), key)
        }
    }
}
