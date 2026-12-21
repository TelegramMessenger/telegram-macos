import XCTest
@testable import Localization

final class LocalizedStringTableTests: XCTestCase {
    func testMixedKeysPreserveOffsetsAcrossSuffixesAndBuilderCopies() {
        var builder = LocalizedStringTable.Builder(capacity: 1)
        builder.set("first", forKey: "First")
        var copy = builder
        let prefix = String(repeating: "LongKey.", count: 256)
        builder.set("accent", forKey: prefix + "e", suffix: "\u{301}")
        builder.set("normalized", forKey: "Ab", suffix: "\u{212a}")
        builder.set("unicode", forKey: "Key.中", suffix: "_one")
        builder.set("last", forKey: "Last", suffix: "_other")
        builder.set("empty", forKey: "")
        copy.set("copy", forKey: "Second")

        let table = LocalizedStringTable(builder)
        XCTAssertEqual(table.count, 6)
        XCTAssertEqual(table["First"], "first")
        XCTAssertEqual(table[prefix + "é"], "accent")
        XCTAssertEqual(table["AbK"], "normalized")
        XCTAssertEqual(table["Key.中_one"], "unicode")
        XCTAssertEqual(table["Last_other"], "last")
        XCTAssertEqual(table[""], "empty")
        XCTAssertNil(table["Second"])
        let other = LocalizedStringTable(copy)
        XCTAssertEqual(other.count, 2)
        XCTAssertEqual(other["Second"], "copy")
        XCTAssertNil(other["Last_other"])
    }

    private func englishCatalog() throws -> [String: String] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Telegram-Mac/en.lproj/Localizable.strings").standardizedFileURL
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: String])
    }

    func testCatalogBuilderTemporaryStorage() {
        let keys = (10000..<24000).map { "Settings.Notifications.Key\($0)" }
        var before = malloc_statistics_t()
        var after = malloc_statistics_t()
        malloc_zone_statistics(nil, &before)
        var builder = LocalizedStringTable.Builder(capacity: keys.count)
        for key in keys {
            builder.set("Value", forKey: key)
        }
        malloc_zone_statistics(nil, &after)
        let bytesPerEntry = MemoryLayout<String>.stride + MemoryLayout<UInt32>.stride + keys[0].utf8.count
        XCTAssertLessThan(Int(after.size_in_use) - Int(before.size_in_use), bytesPerEntry * keys.count + 128 * 1024)
        let longKey = String(repeating: "More.", count: 20000)
        builder.set("Plural", forKey: longKey, suffix: "_other")
        let table = LocalizedStringTable(builder)
        XCTAssertEqual(table.count, keys.count + 1)
        XCTAssertEqual(table[longKey + "_other"], "Plural")
        for key in keys {
            XCTAssertEqual(table[key], "Value")
        }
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

    func testCanonicalAliasesAcrossSuffixesAndLaterOverrides() {
        let prefix = String(repeating: "Category.", count: 20)
        let aliases = "\u{037E}\u{1FEF}\u{212A}"
        let rows = [
            ("", aliases, "initial"),
            (";", "`K", "replacement"),
            (prefix + "\u{212A}", aliases, "long"),
            (prefix + "K;", "\u{1FEF}K", "override"),
            ("K", "\u{301}", "accent"),
            ("\u{212A}", "🎲", "emoji"),
            ("café", "_one", "one"),
            ("cafe", "\u{301}_other", "other")
        ]
        var dictionary: [String: String] = [:]
        var builder = LocalizedStringTable.Builder(capacity: rows.count)
        for (key, suffix, value) in rows {
            builder.set(value, forKey: key, suffix: suffix)
            dictionary[key + suffix] = value
        }
        let table = LocalizedStringTable(builder)
        XCTAssertEqual(table.count, dictionary.count)
        let queries = [
            aliases, ";`K", prefix + "K" + aliases, prefix + "K;`K", "Ḱ", "K🎲",
            "cafe\u{301}_one", "café_other", "K", "Ｋ", "\u{212A}\u{301}x", prefix + "K" + aliases + "."
        ]
        for query in queries {
            XCTAssertEqual(table[query], dictionary[query], query)
            XCTAssertEqual(table[NSString(string: query) as String], dictionary[query], query)
        }
    }

    func testEmptyTable() {
        let table = LocalizedStringTable([:])
        XCTAssertEqual(table.count, 0)
        XCTAssertNil(table["Anything"])
        XCTAssertNil(table[""])
    }
}
