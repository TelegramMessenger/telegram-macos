import XCTest
@testable import Localization

final class LocalizedStringTableTests: XCTestCase {
    private func englishCatalog() throws -> [String: String] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Telegram-Mac/en.lproj/Localizable.strings").standardizedFileURL
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: String])
    }

    func testEnglishCatalogLookupsMatchDictionary() throws {
        let catalog = try englishCatalog()
        let table = LocalizedStringTable(catalog)
        XCTAssertEqual(table.count, catalog.count)
        for (key, value) in catalog {
            XCTAssertEqual(table[key], value, key)
            XCTAssertEqual(table[String(decoding: Array(key.utf8), as: UTF8.self)], value, key)
        }
        for key in catalog.keys.prefix(1000) {
            XCTAssertNil(table[key + ".missing"])
            XCTAssertEqual(table[String(key.dropLast())], catalog[String(key.dropLast())])
        }
    }

    func testPluralSuffixesAndLaterEntriesWin() {
        var builder = LocalizedStringTable.Builder()
        var dict: [String: String] = [:]
        let rows: [(String, String, String)] = [
            ("Chat.Members", "_one", "%d member"),
            ("Chat.Members", "_other", "%d members"),
            ("Chat.Members_one", "", "override one"),
            ("Short", "", "a"),
            ("Short", "", "b"),
            ("Empty", "", ""),
            ("", "", "empty key"),
            ("Ключ", "_one", "кириллица"),
            ("e\u{301}", "", "decomposed"),
        ]
        for (key, suffix, value) in rows {
            builder.set(value, forKey: key, suffix: suffix)
            dict[key + suffix] = value
        }
        let table = LocalizedStringTable(builder)
        XCTAssertEqual(table.count, dict.count)
        for probe in ["Chat.Members_one", "Chat.Members_other", "Chat.Members_few", "Chat.Members", "Short", "Empty", "", "Ключ_one", "Ключ", "\u{e9}", "e\u{301}"] {
            XCTAssertEqual(table[probe], dict[probe], probe.debugDescription)
        }
    }

    func testCanonicallyEquivalentKeys() {
        let dict: [String: String] = ["\u{212A}": "kelvin", "caf\u{e9}": "cafe"]
        let table = LocalizedStringTable(dict)
        for probe in ["K", "\u{212A}", "cafe\u{301}", "caf\u{e9}", "cafe"] {
            XCTAssertEqual(table[probe], dict[probe], probe.debugDescription)
        }
    }

    func testEmptyTable() {
        let table = LocalizedStringTable([:])
        XCTAssertEqual(table.count, 0)
        XCTAssertNil(table["Anything"])
        XCTAssertNil(table[""])
    }
}
