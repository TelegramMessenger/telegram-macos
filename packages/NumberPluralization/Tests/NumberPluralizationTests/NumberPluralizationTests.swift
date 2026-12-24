import NumberPluralization
import XCTest

final class NumberPluralizationTests: XCTestCase {
    func testLanguageCode() {
        let cases: [(String?, UInt32)] = [
            ("RU", 0x7275), ("EN_us", 0x656e), ("PT-BR-raw", 0x7074),
            ("sr-Latn-RS", 0x7372), ("sr_Latn-raw", 0x7372), ("pt-BR_foo-raw", 0x742d6272),
            ("abcdE", 0x62636465), ("RU\0extra", 0x7275),
            ("en_\u{301}ABCD", 0x61626364), ("", 0), (nil, 0)
        ]
        XCTAssertEqual(languageCodehash("É"), languageCodehash("é"))
        XCTAssertEqual(languageCodehash("ΔΣ"), languageCodehash("δς"))
        for (code, expected) in cases {
            XCTAssertEqual(languageCodehash(code), expected, String(describing: code))
        }
    }

    func testICULocaleKeywordsDoNotChangePluralRules() {
        let cases: [(String, NumberPluralizationForm)] = [
            ("fr@calendar=gregorian", .one), ("fr-CA@calendar=gregorian", .one),
            ("pt-PT@numbers=latn", .other), ("pt-Latn-PT@numbers=latn", .other),
            ("pt-BR@numbers=latn", .one), ("pt_AO@numbers=latn", .other),
            ("en-US@collation=search_test", .other), ("en-custom@numbers=latn", .other),
        ]
        for (locale, zeroForm) in cases {
            XCTAssertEqual(numberPluralizationForm(languageCodehash(locale), 0), zeroForm, locale)
        }
        XCTAssertEqual(numberPluralizationForm(languageCodehash("pt-PT@numbers=latn"), 1), .one)
        XCTAssertEqual(numberPluralizationForm(languageCodehash("en-US@collation=search_test"), 1), .one)
        XCTAssertEqual(numberPluralizationForm(languageCodehash("en-custom@numbers=latn"), 1), .other)
    }

    func testKnownPluralRules() {
        let cases: [(String, [Int32], [NumberPluralizationForm])] = [
            ("ru", [1, 2, 5, 11, 12, 21, .min, .max], [.one, .few, .many, .many, .many, .one, .other, .many]),
            ("ar", [0, 1, 2, 3, 10, 11, 99, 100, -1], [.zero, .one, .two, .few, .few, .many, .many, .other, .other]),
            ("cy", [0, 1, 2, 3, 6, 8], [.zero, .one, .two, .few, .many, .other]),
            ("lv", [-10, 0, 1, 9, 10, 11, 19, 20, 21, 22], [.other, .zero, .one, .other, .zero, .zero, .zero, .zero, .one, .other]),
            ("lv-LV", [111], [.zero]), ("lv_LV", [119], [.zero]), ("pt_AO", [0, 1], [.other, .one]), ("ru-RU", [2], [.few]), ("sr-Latn", [3], [.few]),
            ("pt-BR", [0, 1, 2, 1_000_000], [.one, .one, .other, .many]), ("pt-PT", [0, 1, 2, 1_000_000], [.other, .one, .other, .many]),
            ("mt", [0, 1, 2, 3, 10, 11, 19, 20, 102, 103, 111], [.few, .one, .two, .few, .few, .many, .many, .other, .other, .few, .many]),
            ("fr", [0, 1, 2, 999_999, 1_000_000, 1_000_001, 2_000_000], [.one, .one, .other, .other, .many, .other, .many]),
            ("es", [0, 1, 2, 999_999, 1_000_000, 1_000_001, 2_000_000], [.other, .one, .other, .other, .many, .other, .many]),
            ("it", [0, 1, 2, 999_999, 1_000_000, 1_000_001, 2_000_000], [.other, .one, .other, .other, .many, .other, .many]),
            ("ca", [0, 1, 2, 999_999, 1_000_000, 1_000_001, 2_000_000], [.other, .one, .other, .other, .many, .other, .many]),
            ("is", [1, 11, 21, 101, 111], [.one, .other, .one, .one, .other]),
            ("mk", [1, 11, 21, 111, 121], [.one, .other, .one, .other, .one]),
            ("es-419", [1], [.one]), ("fr-CA", [1], [.one]), ("en-translationpack", [1], [.other]), ("en-foo", [1], [.other]),
            ("xx", [0, 1, 2, .min, .max], [.other, .other, .other, .other, .other])
        ]
        let onlyOne = "an az bal ce hu ia ie io ka lij sc sd sdh tr ug uz yi".split(separator: " ").map { (String($0), [0, 1, 2, 11, 21] as [Int32], [.other, .one, .other, .other, .other] as [NumberPluralizationForm]) }
        let zeroAndOne = "as bho bn csw doi fa gu hy kn kok pa pcm si zu".split(separator: " ").map { (String($0), [0, 1, 2, 11, 21] as [Int32], [.one, .one, .other, .other, .other] as [NumberPluralizationForm]) }
        for (language, counts, expected) in cases + onlyOne + zeroAndOne {
            XCTAssertEqual(counts.map { numberPluralizationForm(languageCodehash(language), $0) }, expected, language)
        }
    }
}
