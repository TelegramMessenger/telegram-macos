import XCTest
@testable import Localization

final class BinaryPlistStringTableTests: XCTestCase {
    private func binary(_ object: Any) -> NSData {
        return try! PropertyListSerialization.data(fromPropertyList: object, format: .binary, options: 0) as NSData
    }

    private func sample() -> [String: String] {
        var strings: [String: String] = [
            "": "empty key",
            "A": "a",
            "Short.Key": "Value",
            "Empty.Value": "",
            "Exactly.15.Char": "fifteen",
            "Sixteen.Chars.XY": "sixteen",
            "Cyrillic.Value": "Привет, мир",
            "Emoji.Value": "Dice 🎲 and 👨‍👩‍👧 family",
            "Long.Value": String(repeating: "Длинное значение ", count: 40),
            "Format.Value": "%1$@ sent %2$d messages",
            "Пример": "non-ascii key",
            "Ключ.\u{1F3B2}": "emoji key",
            String(repeating: "Very.Long.Key.", count: 30): "long key",
            "Same": "Same",
        ]
        for index in 0 ..< 40_000 {
            strings["Generated.Key.\(index)"] = index % 3 == 0 ? "Значение \(index)" : "Value \(index)"
        }
        return strings
    }

    func testMatchesDictionary() {
        let strings = sample()
        let table = BinaryPlistStringTable(data: binary(strings))!
        for (key, value) in strings {
            XCTAssertEqual(table[key], value, key)
        }
        for key in ["Short.Ke", "Short.Key.", "short.key", "Missing", "Generated.Key.40000", "Пример.", "Ключ"] {
            XCTAssertNil(table[key], key)
        }
    }

    func testASCIICatalogChecksCanonicalAliasesBeforeReturningAMiss() throws {
        let strings = ["Test.Key": "Letter", "Test;": "Punctuation", "Test`": "Accent", "K;`K": "Combined"]
        let table = try XCTUnwrap(BinaryPlistStringTable(data: binary(strings)))
        let aliases = "\u{212A}\u{037E}\u{1FEF}\u{212A}"
        let queries = [
            "Test.\u{212A}ey", "Test\u{037E}", "Test\u{1FEF}", aliases, aliases + "\u{301}",
            "Café", "Cafe\u{301}", "Test.\u{039A}ey", "Test.🎲", "無効"
        ]
        for query in queries {
            XCTAssertEqual(table[query], strings[query], query)
            XCTAssertEqual(table[NSString(string: query) as String], strings[query], query)
        }
    }

    func testCatalogIndexStorageAndLifetime() throws {
        let count = 10_000
        let catalog = binary(Dictionary(uniqueKeysWithValues: (0..<count).map { ("Catalog.Entry.\($0)", "Value \($0)") }))
        let warmup = try XCTUnwrap(BinaryPlistStringTable(data: catalog))
        XCTAssertEqual(warmup["Catalog.Entry.0"], "Value 0")
        weak var released: BinaryPlistStringTable?
        try autoreleasepool {
            var before = malloc_statistics_t()
            var after = malloc_statistics_t()
            malloc_zone_statistics(nil, &before)
            let tables = try (0..<4).map { _ in try XCTUnwrap(BinaryPlistStringTable(data: catalog)) }
            malloc_zone_statistics(nil, &after)
            released = tables.first
            XCTAssertLessThan(Int(after.size_in_use) - Int(before.size_in_use), tables.count * count * 19)
            for table in tables {
                XCTAssertEqual(table["Catalog.Entry.9999"], "Value 9999")
                XCTAssertNil(table["Catalog.Entry.10000"])
            }
        }
        XCTAssertNil(released)
    }

    func testIndexesBeyondSixteenBitsAndLengthBoundaries() throws {
        var strings = Dictionary(uniqueKeysWithValues: (0...65_536).map { ("Key.\($0)", String($0)) })
        for length in [0, 1, 14, 15, 254, 255, 256, 1024] {
            strings[String(repeating: "K", count: length)] = "Length \(length)"
        }
        strings["Ключ"] = "Значение"
        let table = try XCTUnwrap(BinaryPlistStringTable(data: binary(strings)))
        for (key, value) in strings {
            XCTAssertEqual(table[key], value, key)
        }
        XCTAssertNil(table["Key.65537"])
        XCTAssertNil(table[String(repeating: "K", count: 257)])
    }

    func testLargeCatalogKeepsFullObjectOffsets() throws {
        let prefix = String(repeating: "Long.Key.", count: 24)
        let strings = ["A": String(repeating: "x", count: 1 << 24), prefix + "K.K": "two aliases", "": "empty", "Z": "last"]
        let data = binary(strings)
        XCTAssertGreaterThan(data.length, 0x00ff_ffff)
        let table = try XCTUnwrap(BinaryPlistStringTable(data: data))
        XCTAssertEqual(table["A"]?.utf8.count, 1 << 24)
        XCTAssertEqual(table[prefix + "\u{212A}.\u{212A}"], "two aliases")
        XCTAssertEqual(table[""], "empty")
        XCTAssertEqual(table["Z"], "last")
        XCTAssertNil(table[prefix + "\u{212A}.K."])
    }

    func testBridgedKeys() {
        let strings = sample()
        let table = BinaryPlistStringTable(data: binary(strings))!
        for key in ["Short.Key", "Cyrillic.Value", "Пример", "Generated.Key.17"] {
            let bridged = NSString(string: key) as String
            XCTAssertEqual(table[bridged], strings[key], key)
        }
    }

    func testCanonicalEquivalenceAcrossKeyEncodings() throws {
        let strings = [
            "K": "ASCII",
            "App.\u{212A}ey": "Kelvin sign",
            "caf\u{e9}": "accent",
            "Very.Long.\u{212A}ey.For.The.English.Fallback": "another key"
        ]
        let packed = try XCTUnwrap(BinaryPlistStringTable(data: binary(strings)))
        let unpacked = LocalizedStringTable(strings)
        for key in ["K", "\u{212A}", "App.Key", "App.\u{212A}ey", "cafe\u{301}", "k", "Missing.\u{212A}"] {
            XCTAssertEqual(packed[key], strings[key], key)
            XCTAssertEqual(packed[key], unpacked[key], key)
        }
        XCTAssertEqual(packed["Very.Long.Key.For.The.English.Fallback", 0xCCBFA987AAC30B79], "another key")
        let asciiOnly = try XCTUnwrap(BinaryPlistStringTable(data: binary(["App.Key": "Title"])))
        XCTAssertEqual(asciiOnly["App.\u{212A}ey"], "Title")
    }

    func testMixedCatalogFallbackMatchesDictionaryForBridgedKeysAndMisses() throws {
        let strings = ["Settings.Key": "Title", "Test;": "Punctuation", "café": "Accent"]
        let table = try XCTUnwrap(BinaryPlistStringTable(data: binary(strings)))
        let queries = ["Settings.\u{212A}ey", "Test\u{037E}", "cafe\u{301}", "Missing.Key", "Missing.\u{212A}ey", "Résumé"]
        for query in queries {
            let bridged = NSString(string: query) as String
            XCTAssertEqual(table[bridged], strings[query], query)
            XCTAssertEqual(table[query], strings[query], query)
        }
    }

    func testRejectsMalformedData() {
        let valid = binary(["Key": "Value"])
        XCTAssertNotNil(BinaryPlistStringTable(data: valid))
        for length in [0, 8, 40, valid.length - 1] {
            let truncated = valid.subdata(with: NSRange(location: 0, length: min(length, valid.length))) as NSData
            XCTAssertNil(BinaryPlistStringTable(data: truncated))
        }
        let xml = try! PropertyListSerialization.data(fromPropertyList: ["Key": "Value"], format: .xml, options: 0) as NSData
        XCTAssertNil(BinaryPlistStringTable(data: xml))
        XCTAssertNil(BinaryPlistStringTable(data: binary(["Key": 1])))
        XCTAssertNil(BinaryPlistStringTable(data: binary(["Key", "Value"])))
        var corrupted = Data(referencing: valid)
        for index in 8 ..< corrupted.count {
            var copy = corrupted
            copy[index] = 0xFF
            if let table = BinaryPlistStringTable(data: copy as NSData) {
                _ = table["Key"]
            }
        }
        corrupted[corrupted.count - 1] = 0xFF
        XCTAssertNil(BinaryPlistStringTable(data: corrupted as NSData))
    }

    func testConcurrentLookups() {
        let strings = sample()
        let table = BinaryPlistStringTable(data: binary(strings))!
        let keys = Array(strings.keys)
        let lock = NSLock()
        var failures = 0
        DispatchQueue.concurrentPerform(iterations: 8) { worker in
            var local = 0
            for index in stride(from: worker, to: keys.count, by: 8) {
                if table[keys[index]] != strings[keys[index]] {
                    local += 1
                }
            }
            lock.lock()
            failures += local
            lock.unlock()
        }
        XCTAssertEqual(failures, 0)
    }
}
