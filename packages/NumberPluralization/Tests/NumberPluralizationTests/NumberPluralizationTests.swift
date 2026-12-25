@testable import NumberPluralization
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
            ("pt-PT", [.min, -1_000_000, -2, -1], [.other, .many, .other, .one]),
            ("pt-BR", [.min, -1], [.other, .one]),
            ("be", [4, -10, -1, 112], [.few, .many, .other, .many]),
            ("hr", [1, 4, 5, 11, 12, 21, 22, 111], [.one, .few, .other, .other, .other, .one, .few, .other]),
            ("lt", [0, 1, 2, 9, 10, 11, 19, 21, 22, 111, -1], [.other, .one, .few, .few, .other, .other, .other, .one, .few, .other, .other]),
            ("ksh", [0, 1, 2], [.zero, .one, .other]),
            ("lag", [0, 1, 2], [.zero, .one, .other]),
            ("shi", [0, 1, 2, 10, 11], [.one, .one, .few, .few, .other]),
            ("he", [0, 1, 2, 3, 10, 20, 21, -10], [.other, .one, .two, .other, .other, .other, .other, .other]),
            ("gl", [1, 2, 999_999, 1_000_000, 2_000_000, 1_000_001], [.one, .other, .other, .many, .many, .other]),
            ("gv", [0, 1, 2, 3, 10, 12, 20, 21, 22, 40, 42, 100], [.few, .one, .two, .other, .other, .two, .few, .one, .two, .few, .two, .few]),
            ("kw", [0, 1, 2, 3, 21, 22, 23, 41, 100, 1_000, 100_000], [.zero, .one, .two, .few, .many, .two, .few, .many, .other, .two, .two]),
            ("fil", [0, 1, 2, 3, 4, 5, 6, 7, 9, 10, 14, 19, 20], [.one, .one, .one, .one, .other, .one, .other, .one, .other, .one, .other, .other, .one]),
            ("tl", [1, 2, 3, 4, 6, 9, 24], [.one, .one, .one, .other, .other, .other, .other]),
            ("lld", [1, 2, 999_999, 1_000_000], [.one, .other, .other, .many]),
            ("scn", [1, 2, 1_000_000], [.one, .other, .many]),
            ("vec", [1, 2, 2_000_000], [.one, .other, .many]),
            ("ceb", [0, 1, 3, 4, 6, 9, 10, 14, 24], [.one, .one, .one, .other, .other, .other, .one, .other, .other]),
            ("sat", [1, 2, 3], [.one, .two, .other]),
            ("dsb", [1, 2, 3, 4, 5, 101, 102, 103, 111], [.one, .two, .few, .few, .other, .one, .two, .few, .other]),
            ("hsb", [1, 2, 3, 4, 5, 101, 102, 103, 111], [.one, .two, .few, .few, .other, .one, .two, .few, .other]),
            ("sgs", [1, 2, 3, 9, 10, 11, 12, 19, 21, 22, 111], [.one, .two, .few, .few, .other, .other, .other, .other, .one, .few, .other]),
            ("cs", [0, 1, 2, 4, 5, 22], [.other, .one, .few, .few, .other, .other]),
            ("sk", [1, 3, 5], [.one, .few, .other]),
            ("br", [0, 1, 2, 3, 4, 5, 9, 10, 11, 12, 19, 21, 22, 29, 71, 72, 73, 91, 92, 99, 1_000_000], [.other, .one, .two, .few, .few, .other, .few, .other, .other, .other, .other, .one, .two, .few, .other, .other, .other, .other, .other, .other, .many]),
            ("sl", [0, 1, 2, 3, 4, 5, 101, 102, 104, 105], [.other, .one, .two, .few, .few, .other, .one, .two, .few, .other]),
            ("pl", [0, 1, 2, 4, 5, 11, 12, 14, 21, 22, 25, 112, -1, -10], [.many, .one, .few, .few, .many, .many, .many, .many, .many, .few, .many, .many, .other, .many]),
            ("gd", [0, 1, 2, 3, 10, 11, 12, 13, 19, 20], [.other, .one, .two, .few, .few, .one, .two, .few, .few, .other]),
            ("gv", [0, 1, 2, 3, 11, 12, 20, 21, 30, 40], [.one, .one, .one, .other, .one, .one, .one, .one, .other, .one]),
            ("ro", [0, 1, 2, 19, 20, 100, 101, 119, 120], [.few, .one, .few, .few, .other, .other, .few, .few, .other]),
            ("mo", [2, 20], [.few, .other]),
            ("ga", [0, 1, 2, 3, 6, 7, 10, 11], [.other, .one, .two, .few, .few, .many, .many, .other]),
            ("ff", [0, 1, 2, 1_000_000], [.one, .one, .other, .other]),
            ("kab", [0, 1, 2], [.one, .one, .other]),
            ("iu", [0, 1, 2, 3], [.other, .one, .two, .other]),
            ("sms", [1, 2, 3], [.one, .two, .other]),
            ("tzm", [0, 1, 2, 10, 11, 99, 100], [.one, .one, .other, .other, .one, .one, .other]),
            ("de", [-1, 0, 1, 2, 1_000_000], [.other, .other, .one, .other, .other]),
            ("zu", [-1], [.other]),
            ("xx", [0, 1, 2, .min, .max], [.other, .other, .other, .other, .other])
        ]
        let onlyOne = "an az bal ce hu ia ie io ka lij sc sd sdh tr ug uz yi".split(separator: " ").map { (String($0), [0, 1, 2, 11, 21] as [Int32], [.other, .one, .other, .other, .other] as [NumberPluralizationForm]) }
        let zeroAndOne = "as bho bn csw doi fa gu hy kn kok pa pcm si tg zu".split(separator: " ").map { (String($0), [0, 1, 2, 11, 21] as [Int32], [.one, .one, .other, .other, .other] as [NumberPluralizationForm]) }
        for (language, counts, expected) in cases + onlyOne + zeroAndOne {
            XCTAssertEqual(counts.map { numberPluralizationForm(languageCodehash(language), $0) }, expected, language)
        }
    }

    func testEveryLanguageHasOneRule() {
        XCTAssertEqual(PluralRule.ofLanguage.count, 187)
        XCTAssertEqual(numberPluralizationForm(0, 1), .other)
    }
}
