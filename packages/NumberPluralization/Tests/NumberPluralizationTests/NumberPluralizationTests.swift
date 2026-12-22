import NumberPluralization
import XCTest

final class NumberPluralizationTests: XCTestCase {
    func testLanguageCode() {
        let cases: [(String?, UInt32)] = [
            ("RU", 0x7275), ("EN_us", 0x656e), ("PT-BR-raw", 0x7074),
            ("sr_Latn-raw", 0x7372), ("pt-BR_foo-raw", 0x742d6272),
            ("abcdE", 0x62636465), ("RU\0extra", 0x7275),
            ("en_\u{301}ABCD", 0x61626364), ("", 0), (nil, 0)
        ]
        XCTAssertEqual(languageCodehash("É"), languageCodehash("é"))
        XCTAssertEqual(languageCodehash("ΔΣ"), languageCodehash("δς"))
        for (code, expected) in cases {
            XCTAssertEqual(languageCodehash(code), expected, String(describing: code))
        }
    }

    func testKnownPluralRules() {
        let cases: [(String, [Int32], [NumberPluralizationForm])] = [
            ("ru", [1, 2, 5, 11, 12, 21, .min, .max], [.one, .few, .many, .many, .many, .one, .other, .many]),
            ("ar", [0, 1, 2, 3, 10, 11, 99, 100, -1], [.zero, .one, .two, .few, .few, .many, .many, .other, .other]),
            ("cy", [0, 1, 2, 3, 6, 8], [.zero, .one, .two, .few, .many, .other]),
            ("xx", [0, 1, 2, .min, .max], [.other, .other, .other, .other, .other])
        ]
        for (language, counts, expected) in cases {
            XCTAssertEqual(counts.map { numberPluralizationForm(languageCodehash(language), $0) }, expected, language)
        }
    }
}
