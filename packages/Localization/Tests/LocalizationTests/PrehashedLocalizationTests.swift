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

    func testEmptyArgumentsUseTheRequestedKeyAndStillApplyFormatting() {
        let primary = Language(languageCode: "fr", customPluralizationCode: nil, strings: [:])
        let secondary = Language(languageCode: "en", customPluralizationCode: nil, strings: [
            "Test.Count_ZeroValueHolder": "None",
            "Test.Count_one": "%d item",
            "Test.Count_other": "[%d] items",
            "App.Format": "From %@",
            "App": "100%",
            "App.Zero": "UndefinedKey"
        ])
        let language = TelegramLocalization(primaryLanguage: primary, secondaryLanguage: secondary, localizedName: "Custom")
        let recorder = LocalizedTextRecorder(value: "Alice")
        LocalizedArguments.record(recorder) {
            let formatted = translate(key: "App.Format", hash: nil, ["Alice"], language: language)
            XCTAssertEqual(recorder.range, NSRange(location: 5, length: 5))
            XCTAssertEqual(translate(key: "Test.Count_other", hash: nil, [], language: language, pluralHashes: testCountHashes), "[] items")
            XCTAssertNil(recorder.range)
            XCTAssertEqual(recorder.range(in: formatted), NSRange(location: 5, length: 5))
            XCTAssertEqual(translate(key: "Test.Count_other", hash: nil, [], language: language), "[] items")
            XCTAssertEqual(translate(key: "App.Format", hash: 0x17A280197E3EF5DA, [], language: language), "From ")
            XCTAssertEqual(translate(key: "App", hash: 0x66A9F0C495DE30B7, [], language: language), "100%")
            XCTAssertEqual(translate(key: "App.Missing", hash: nil, [], language: language), "App.Missing")
            XCTAssertEqual(translate(key: "App.Format", hash: nil, ["Alice"], language: language), formatted)
            XCTAssertNotNil(recorder.range)
            XCTAssertEqual(translate(key: "App.Zero", hash: 0xF631BA8F0F218F37, [], language: language), "UndefinedKey")
            XCTAssertNil(recorder.range)
        }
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

    func testPluralRulesFollowEachSnapshotAndCustomCodePrecedence() {
        let strings = ["Test.Count_few": "few %d", "Test.Count_other": "other %d"]
        let russian = Language(languageCode: "ru_RU", customPluralizationCode: nil, strings: strings)
        let english = Language(languageCode: "en", customPluralizationCode: nil, strings: strings)
        let russianOverride = Language(languageCode: "en", customPluralizationCode: "RU-raw", strings: strings)
        let englishOverride = Language(languageCode: "ru", customPluralizationCode: "en", strings: strings)
        let cases: [(Language, Language?, String, String)] = [
            (russian, nil, "ru_RU", "few 2"),
            (russian, english, "en", "other 2"),
            (english, russianOverride, "RU-raw", "few 2"),
            (englishOverride, russianOverride, "en", "other 2"),
            (russianOverride, englishOverride, "RU-raw", "few 2")
        ]
        let snapshots = cases.map { TelegramLocalization(primaryLanguage: $0.0, secondaryLanguage: $0.1, localizedName: "Test") }
        for index in cases.indices.reversed() {
            let language = snapshots[index]
            XCTAssertEqual(language.pluralizationCode, cases[index].2)
            XCTAssertEqual(translate(key: "Test.Count_other", hash: nil, [2], language: language), cases[index].3)
            XCTAssertEqual(translate(key: "Test.Count_other", hash: nil, [2], language: language, pluralHashes: testCountHashes), cases[index].3)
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

    func testZeroWithoutItsOwnFormsUsesTheLanguagePluralForm() {
        let russian = Language(languageCode: "ru", customPluralizationCode: nil, strings: ["Test.Count_one": "%d single", "Test.Count_few": "%d few", "Test.Count_many": "%d many", "Test.Count_other": "%d other"])
        let language = TelegramLocalization(primaryLanguage: russian, secondaryLanguage: nil, localizedName: "Russian")
        XCTAssertEqual([0, 1, 5].map { translate(key: "Test.Count_other", hash: nil, [$0], language: language) }, ["0 many", "1 single", "5 many"])
    }

    func testSingularTextWithoutTheCountIsUsedOnlyForOne() {
        for (code, counts, expected) in [("fr", [0, 1, 2], ["0 left", "one left", "2 left"]), ("lt", [1, 10, 21, 22], ["one left", "10 left", "21 left", "22 left"])] {
            let language = TelegramLocalization(primaryLanguage: Language(languageCode: code, customPluralizationCode: nil, strings: ["Test.Count_one": "one left", "Test.Count_other": "%d left"]), secondaryLanguage: nil, localizedName: code)
            XCTAssertEqual(counts.map { translate(key: "Test.Count_other", hash: nil, [$0], language: language) }, expected, code)
        }
    }

    func testPluralKeysKeepTheEntirePrefixAcrossLanguages() {
        for base in ["", "Counter_", "👩🏽‍💻.Cafe\u{301}._other", "A.Long.Name.For.A.Pluralized.Field"] {
            let primary = Language(languageCode: "ru", customPluralizationCode: nil, strings: [
                base + "_ZeroValueHolder": "empty",
                base + "_one": "single %d",
                base + "_other": "default %d",
            ])
            let secondary = Language(languageCode: "ru", customPluralizationCode: nil, strings: [
                base + "_few": "few %d",
            ])
            let language = TelegramLocalization(primaryLanguage: primary, secondaryLanguage: secondary, localizedName: "Test")
            let key = (base + "_other") as NSString
            for (count, expected) in [(0, "empty"), (1, "single 1"), (2, "few 2"), (5, "default 5")] {
                XCTAssertEqual(translate(key: key as String, hash: nil, [count], language: language), expected, base)
            }
        }
    }

    #if DEBUG
    func testTextsWithoutATranslationUseTheEnglishPluralRule() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        func install(_ catalog: String) throws {
            try XCTUnwrap(catalog.data(using: .utf16)).write(to: file)
            XCTAssertNotNil(reloadEnglishCatalog(from: file))
        }
        addTeardownBlock {
            try? install("\"Test.Reset\" = \"Test.Reset\";")
            try? FileManager.default.removeItem(at: file)
        }
        try install("\"Test.Count_one\" = \"the selected day\"; \"Test.Count_other\" = \"%d selected days\";")
        func check(_ language: TelegramLocalization, _ cases: [(Int, String)]) {
            for (count, expected) in cases {
                XCTAssertEqual(translate(key: "Test.Count_other", hash: nil, [count], language: language), expected, language.languageCode)
                XCTAssertEqual(translate(key: "Test.Count_other", hash: nil, [count], language: language, pluralHashes: testCountHashes), expected, language.languageCode)
            }
        }
        let russian = Language(languageCode: "ru", customPluralizationCode: nil, strings: ["Test.Count_one": "%d день", "Test.Count_few": "%d дня", "Test.Count_other": "%d дней"])
        let persian = Language(languageCode: "fa", customPluralizationCode: nil, strings: ["Test.Count_one": "", "Test.Count_other": "%d روز"])
        let custom = Language(languageCode: "custom", customPluralizationCode: nil, strings: ["Test.Title": "Title"])
        let overlay = Language(languageCode: "custom", customPluralizationCode: nil, strings: ["Test.Count_other": "%d روز"])
        let untranslated = Language(languageCode: "fa", customPluralizationCode: nil, strings: ["Test.Count_one": "", "Test.Count_other": ""])
        for (primary, secondary) in [(persian, nil), (custom, persian), (overlay, untranslated)] {
            check(TelegramLocalization(primaryLanguage: primary, secondaryLanguage: secondary, localizedName: "Persian"), [(0, "0 روز"), (1, "1 روز"), (2, "2 روز")])
        }
        for form in ["zero", "ZeroValueHolder"] {
            let zero = Language(languageCode: "fa", customPluralizationCode: nil, strings: ["Test.Count_one": "", "Test.Count_other": "%d روز", "Test.Count_\(form)": "هیچ"])
            check(TelegramLocalization(primaryLanguage: zero, secondaryLanguage: nil, localizedName: form), [(0, "هیچ"), (1, "1 روز")])
        }
        for code in ["ru", "fr", "ja"] {
            let empty = Language(languageCode: code, customPluralizationCode: nil, strings: ["Test.Count_other": ""])
            let english = [(0, "0 selected days"), (1, "the selected day"), (2, "2 selected days"), (21, "21 selected days")]
            check(TelegramLocalization(primaryLanguage: empty, secondaryLanguage: nil, localizedName: code), english)
            check(TelegramLocalization(primaryLanguage: empty, secondaryLanguage: russian, localizedName: code), [(2, "2 дня"), (21, "21 день")])
        }
        check(TelegramLocalization(primaryLanguage: russian, secondaryLanguage: nil, localizedName: "ru"), [(1, "1 день"), (2, "2 дня"), (5, "5 дней"), (21, "21 день")])
        for (form, cases) in [("many", [(0, "0 дней"), (5, "5 дней"), (21, "21 selected days")]), ("other", [(0, "0 дней"), (1, "the selected day"), (2, "2 дней"), (21, "21 дней")])] {
            let partial = Language(languageCode: "ru", customPluralizationCode: nil, strings: ["Test.Count_\(form)": "%d дней"])
            check(TelegramLocalization(primaryLanguage: partial, secondaryLanguage: nil, localizedName: form), cases)
        }
    }

    func testCheckoutPluralUsesTheExplicitZeroBeforeTheFallback() {
        for base in ["CheckoutPreview.Item", "🗓️.Events_"] {
            let other = base + "_other"
            let zero = base + "_zero"
            let wrong = base + "__zero"
            var visited: [String] = []
            let text = formatLoomCheckoutString(other, [0]) { key in
                visited.append(key)
                switch key {
                case zero: return "explicit zero"
                case wrong: return "another key"
                case other: return "fallback %d"
                default: return nil
                }
            }
            XCTAssertEqual(text, "explicit zero")
            XCTAssertEqual(visited, [base + "_ZeroValueHolder", zero])
        }
    }

    func testCheckoutPluralUsesTheSameZeroOverrideKey() {
        let text = formatLoomCheckoutString("🗓️.Events__other", [0]) { key in
            key == "🗓️.Events__ZeroValueHolder" ? "empty" : nil
        }
        XCTAssertEqual(text, "empty")
    }
    #endif

    func testEnglishZeroUsesTheZeroValueHolder() {
        let primary = Language(languageCode: "en", customPluralizationCode: nil, strings: [
            "Test.Count_ZeroValueHolder": "No items",
            "Test.Count_one": "%d item",
            "Test.Count_other": "%d items",
        ])
        let language = TelegramLocalization(primaryLanguage: primary, secondaryLanguage: nil, localizedName: "English")
        for (count, expected) in [(0, "No items"), (1, "1 item"), (2, "2 items")] {
            XCTAssertEqual(translate(key: "Test.Count_other", hash: nil, [count], language: language, pluralHashes: testCountHashes), expected)
            XCTAssertEqual(translate(key: "Test.Count_other", hash: nil, [count], language: language), expected)
        }
    }
}
