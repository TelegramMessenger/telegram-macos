import XCTest
@testable import Localization

final class PrehashedLocalizationTests: XCTestCase {
    private let testCountHashes = LocalizedPluralHashes(
        zeroHolder: 0x8F6448CA26699C95,
        zero: 0x9DA7C5FCA5684C58,
        one: 0x3A6C149A92F71B17,
        two: 0xEF5B38431ED798F1,
        few: 0x93A1EB0F29DCC393,
        many: 0xF806C9A8D427089C,
        other: 0x7683F3A63A612E0B
    )

    func testPrecomputedHashesMatchBothEnglishTableFormats() throws {
        let fixtures: [(key: String, hash: UInt64, value: String)] = [
            ("", 0x7D0CAE22B0AFC763, "Empty key"),
            ("App", 0x66A9F0C495DE30B7, "Short key"),
            ("App.Zero", 0xF631BA8F0F218F37, "Eight bytes"),
            ("App.Format", 0x17A280197E3EF5DA, "Translate %@"),
            ("Very.Long.Key.For.The.English.Fallback", 0xCCBFA987AAC30B79, "Привет 👋"),
        ]
        let strings = Dictionary(uniqueKeysWithValues: fixtures.map { ($0.key, $0.value) })
        let data = try PropertyListSerialization.data(fromPropertyList: strings, format: .binary, options: 0)
        let packed = EnglishFallbackCatalog.packed(try XCTUnwrap(BinaryPlistStringTable(data: data as NSData)))
        let unpacked = EnglishFallbackCatalog.table(LocalizedStringTable(strings))

        for catalog in [packed, unpacked] {
            for (key, hash, value) in fixtures {
                XCTAssertEqual(catalog.resolve(key, asciiHash: hash), value, key)
            }
            XCTAssertEqual(catalog.resolve("App.Missing", asciiHash: 0xB415773069432358), "App.Missing")
            XCTAssertEqual(catalog.resolve("Cpp", asciiHash: 0x66A9F0C495DE30B7), "Cpp")
        }
    }

    func testHashedAndNamedTranslationUseTheSameLanguageSnapshotAndFormatting() {
        let primary = Language(languageCode: "fr", customPluralizationCode: nil, strings: [
            "App.Format": "%2$@ vers %1$@",
            "App.Empty": "",
        ])
        let secondary = Language(languageCode: "en", customPluralizationCode: nil, strings: [
            "App.Format": "%1$@ to %2$@",
            "App.Empty": "Secondary text",
        ])
        let french = TelegramLocalization(primaryLanguage: primary, secondaryLanguage: secondary, localizedName: "French")
        let english = TelegramLocalization(primaryLanguage: secondary, secondaryLanguage: nil, localizedName: "English")
        let recipient = "👩🏽‍💻 Alice"
        let sender = "Bob"
        let recorder = LocalizedTextRecorder(value: sender)
        let formatted = LocalizedArguments.record(recorder) {
            translate(key: "App.Format", hash: 0x17A280197E3EF5DA, [sender, recipient], language: french)
        }

        XCTAssertEqual(formatted, "\(recipient) vers \(sender)")
        XCTAssertEqual(recorder.range(in: formatted), NSRange(location: ("\(recipient) vers " as NSString).length, length: 3))
        XCTAssertEqual(formatted, translate(key: "App.Format", hash: nil, [sender, recipient], language: french))
        XCTAssertEqual(translate(key: "App.Format", hash: 0x17A280197E3EF5DA, [sender, recipient], language: english), "\(sender) to \(recipient)")
        XCTAssertEqual(translate(key: "App.Empty", hash: 0x55B803C747FA50FF, [], language: french), "Secondary text")
        XCTAssertEqual(translate(key: "App.Missing", hash: 0xB415773069432358, [], language: french), "App.Missing")
    }

    func testHashedPluralMatchesNamedPluralWithZeroAndSecondaryForms() {
        let primary = Language(languageCode: "custom", customPluralizationCode: "ru", strings: [
            "Test.Count_ZeroValueHolder": "None",
            "Test.Count_one": "%d item",
            "Test.Count_few": "",
            "Test.Count_other": "%d items",
        ])
        let secondary = Language(languageCode: "en", customPluralizationCode: nil, strings: [
            "Test.Count_few": "%d items (few)",
        ])
        let language = TelegramLocalization(primaryLanguage: primary, secondaryLanguage: secondary, localizedName: "Custom")
        let cases: [(Int, String)] = [
            (0, "None"),
            (1, "1 item"),
            (2, "2 items (few)"),
            (5, "5 items"),
            (21, "21 item"),
            (Int.min, "\(Int.min) items"),
        ]
        for (count, expected) in cases {
            let hashed = translate(key: "Test.Count_other", hash: nil, [count], language: language, pluralHashes: testCountHashes)
            let named = translate(key: "Test.Count_other", hash: nil, [count], language: language)
            XCTAssertEqual(hashed, expected, "Count \(count)")
            XCTAssertEqual(hashed, named, "Count \(count)")
        }
    }

    func testPrecomputedHashesSupportEveryPluralForm() {
        let primary = Language(languageCode: "cy", customPluralizationCode: nil, strings: [
            "Test.Count_zero": "zero %d",
            "Test.Count_one": "one %d",
            "Test.Count_two": "two %d",
            "Test.Count_few": "few %d",
            "Test.Count_many": "many %d",
            "Test.Count_other": "other %d",
        ])
        let language = TelegramLocalization(primaryLanguage: primary, secondaryLanguage: nil, localizedName: "Welsh")
        let cases: [(Int, String)] = [
            (0, "zero 0"),
            (1, "one 1"),
            (2, "two 2"),
            (3, "few 3"),
            (6, "many 6"),
            (7, "other 7"),
        ]
        for (count, expected) in cases {
            let hashed = translate(key: "Test.Count_other", hash: nil, [count], language: language, pluralHashes: testCountHashes)
            XCTAssertEqual(hashed, expected)
        }
    }
}
