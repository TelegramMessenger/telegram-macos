import LoomTelegram
import XCTest

final class PluralFormsTests: XCTestCase {
    private func first(_ language: String, _ counts: [Int]) -> [String?] {
        counts.map { LoomPluralForms(language: language).suffixes(for: $0).first }
    }

    func testEveryLanguageHasItsOwnForms() {
        XCTAssertEqual(first("en-US", [1, 2, 21]), ["_one", "_other", "_other"])
        XCTAssertEqual(first("ru-RU", [2]), ["_few"])
        XCTAssertEqual(first("en_\u{301}ABCD", [1]), ["_other"])
        XCTAssertEqual(first("ru_русский", [2]), ["_few"])
        XCTAssertEqual(first("en-foo-raw", [1]), ["_one"])
        XCTAssertEqual(first("ru", [1, 2, 5, 11, 21, -2]), ["_one", "_few", "_many", "_many", "_one", "_few"])
        XCTAssertEqual(first("pl-PL", [1, 2, 5, 12, 22]), ["_one", "_few", "_many", "_many", "_few"])
        XCTAssertEqual(first("ar", [1, 2, 3, 11, 100]), ["_one", "_two", "_few", "_many", "_other"])
        XCTAssertEqual(first("zh-Hans-CN", [1, 2]), ["_other", "_other"])
    }

    func testATextForZeroComesFirstAndTheGeneralOneLast() {
        XCTAssertEqual(LoomPluralForms(language: "en").suffixes(for: 0), ["_zero", "_other", "_other"])
        XCTAssertEqual(LoomPluralForms(language: "ru").suffixes(for: 0), ["_zero", "_many", "_other"])
        XCTAssertEqual(LoomPluralForms(language: "ru").suffixes(for: 3), ["_few", "_other"])
        XCTAssertEqual(LoomPluralForms(language: "pt-BR").suffixes(for: 0), ["_zero", "_one", "_other"])
        XCTAssertEqual(LoomPluralForms(language: "pt_AO").suffixes(for: 0), ["_zero", "_other", "_other"])
    }

    func testNumbersBeyond32Bits() {
        XCTAssertEqual(first("ru", [1_000_001, 1_000_003, 5_000_000_021, .max, .min]), ["_one", "_few", "_one", "_many", "_many"])
        XCTAssertEqual(first("es", [999_999, 1_000_000, 7_000_000_000, 7_000_000_001]), ["_other", "_many", "_many", "_other"])
    }
}
