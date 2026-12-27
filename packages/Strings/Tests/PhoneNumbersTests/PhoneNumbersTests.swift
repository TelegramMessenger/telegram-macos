import XCTest
@testable import PhoneNumbers

final class PhoneNumbersTests: XCTestCase {
    private func check(_ cases: [(String, String, String?)], line: UInt = #line) {
        for (text, international, region) in cases {
            let number = PhoneNumber(text)
            XCTAssertEqual(number?.international, international, text, line: line)
            XCTAssertEqual(number?.regionCode, region, text, line: line)
        }
    }

    func testEverySampleKeepsItsFormatAndRegion() {
        var codes = Set<Int>()
        for line in phoneNumberSamples.components(separatedBy: "\n") {
            let fields = line.split(separator: " ", maxSplits: 2).map(String.init)
            codes.insert(Int(fields[0])!)
            for sample in fields[2].components(separatedBy: ", ") {
                let number = PhoneNumber(fields[0] + sample.filter { $0.isNumber })
                XCTAssertEqual(number?.international, "+\(fields[0]) \(sample)")
                XCTAssertEqual(number?.callingCode, Int(fields[0]), sample)
                XCTAssertEqual(number?.regionCode ?? "-", fields[1], sample)
            }
        }
        XCTAssertEqual(codes, Set(phoneNumberTable.keys))
    }

    func testPunctuationIsIgnored() {
        check([
            ("+79991234567", "+7 999 123-45-67", "RU"),
            ("1 (415) 555-2671", "+1 415-555-2671", "US"),
            ("+1.415.555.2671", "+1 415-555-2671", "US"),
            ("44 20/7946/0958", "+44 20 7946 0958", "GB"),
            ("7\u{A0}999\u{A0}123\u{A0}45\u{A0}67", "+7 999 123-45-67", "RU"),
            ("49 [30] 1234567", "+49 30 1234567", "DE"),
            ("7\u{2011}999\u{2013}123\u{2212}45\u{FF0D}67", "+7 999 123-45-67", "RU"),
            ("7\u{2060}999\u{AD}1234\u{200B}567", "+7 999 123-45-67", "RU"),
            ("86\u{FF08}138\u{FF09}12345678", "+86 138 1234 5678", "CN"),
            ("81~3~1234~5678", "+81 31234 ext. 5678", "JP"),
            ("++14155552671", "+1 415-555-2671", "US"),
            ("\u{FF0B}14155552671", "+1 415-555-2671", "US"),
            ("79991234567 ...", "+7 999 123-45-67", "RU"),
            ("79991234567\n", "+7 999 123-45-67", "RU"),
            ("79991234567 \u{1F4DE}", "+7 999 123-45-67", "RU"),
        ])
    }

    func testOtherDigitsAndLettersAreRead() {
        check([
            ("\u{FF17}\u{FF19}\u{FF19}\u{FF19}\u{FF11}\u{FF12}\u{FF13}\u{FF14}\u{FF15}\u{FF16}\u{FF17}", "+7 999 123-45-67", "RU"),
            ("\u{669}\u{667}\u{661}\u{665}\u{660}\u{661}\u{662}\u{663}\u{664}\u{665}\u{666}\u{667}", "+971 50 123 4567", "AE"),
            ("\u{6F9}\u{6F8}\u{6F9}\u{6F1}\u{6F2}\u{6F3}\u{6F4}\u{6F5}\u{6F6}\u{6F7}\u{6F8}\u{6F9}", "+98 912 345 6789", "IR"),
            ("1 800 FLOWERS", "+1 800-356-9377", "US"),
            ("1800flowers", "+1 800-356-9377", "US"),
            ("1415ab5552671", "+1 415-555-2671", "US"),
            ("1415abc5552671", "+1 4152225552671", nil),
        ])
    }

    func testExtensionsUseTheLabelOfTheCallingCode() {
        check([
            ("14155552671 ext. 55", "+1 415-555-2671 ext. 55", "US"),
            ("14155552671x55", "+1 415-555-2671 ext. 55", "US"),
            ("14155552671X55", "+1 415-555-2671 ext. 55", "US"),
            ("14155552671,,55", "+1 415-555-2671 ext. 55", "US"),
            ("14155552671 , 55", "+1 415-555-2671 ext. 55", "US"),
            ("14155552671#55", "+1 415-555-2671 ext. 55", "US"),
            ("14155552671;ext=55", "+1 415-555-2671 ext. 55", "US"),
            ("14155552671 extensi\u{F3}n 55", "+1 415-555-2671 ext. 55", "US"),
            ("14155552671 extensio\u{301}n 55", "+1 415-555-2671 ext. 55", "US"),
            ("14155552671 \u{FF45}\u{FF58}\u{FF54}\u{FF4E} 55", "+1 415-555-2671 ext. 55", "US"),
            ("14155552671 int: 55#", "+1 415-555-2671 ext. 55", "US"),
            ("14155552671 - 55#", "+1 415-555-2671 ext. 55", "US"),
            ("14155552671 x\u{665}\u{665}", "+1 415-555-2671 ext. \u{665}\u{665}", "US"),
            ("14155552671 x1/x2", "+1 415-555-2671", "US"),
            ("442079460958 x55", "+44 20 7946 0958 x55", "GB"),
            ("40213456789 x55", "+40 21 345 6789 int 55", "RO"),
            ("5111234567 x55", "+51 1 1234567 Anexo 55", "PE"),
            ("59821234567 x55", "+598 2123 4567 int. 55", "UY"),
            ("886221234567 x55", "+886 2 2123 4567#55", "TW"),
        ])
    }

    func testTelephoneAddresses() {
        check([
            ("tel:4155552671;phone-context=+1", "+1 415-555-2671", "US"),
            ("tel:+14155552671;phone-context=example.com", "+1 415-555-2671", "US"),
            ("14155552671;isub=12345", "+1 415-555-2671", "US"),
            ("14155552671;phone-context=+1", "+1 55552671", nil),
            ("tel:4155552671;phone-context=+1;x=y", "+1 415-555-2671", "US"),
        ])
    }

    func testNationalPrefixesAreDropped() {
        check([
            ("44 (0) 20 7946 0958", "+44 20 7946 0958", "GB"),
            ("7 8 999 123 45 67", "+7 999 123-45-67", "RU"),
            ("49 0 30 1234567", "+49 30 1234567", "DE"),
            ("1 1 415 555 2671", "+1 415-555-2671", "US"),
            ("52 044 55 1234 5678", "+52 1 55 1234 5678", "MX"),
            ("54 0 11 15 2345 6789", "+54 9 11 2345-6789", "AR"),
            ("55 0 15 11 2345 6789", "+55 11 2345-6789", "BR"),
            ("55 0 11 2345 6789", "+55 11 2345-6789", "BR"),
            ("378 886377", "+378 (0549) 886377", "SM"),
            ("378 0549 886377", "+378 (0549) 886377", "SM"),
            ("36 06 1 234 5678", "+36 1 234 5678", "HU"),
            ("86 17951 138 1234 5678", "+86 138 1234 5678", "CN"),
        ])
    }

    func testLeadingZerosBecomeOne() {
        check([
            ("390612345678", "+39 06 1234 5678", "IT"),
            ("39000612345678", "+39 06 1234 5678", "IT"),
            ("3900", "+39 00", nil),
            ("39000", "+39 00", nil),
            ("88800326587", "+888 0326587", "001"),
            ("888000123", "+888 0123", "001"),
            ("8880001234567", "+888 01234567", "001"),
            ("2250123456", "+225 0123456", "CI"),
        ])
    }

    func testShortLongAndUnassignedNumbers() {
        check([
            ("7999", "+7 999", nil),
            ("4420", "+44 20", nil),
            ("44207946", "+44 207946", nil),
            ("4420794609581", "+44 20794609581", nil),
            ("441234567890123456", "+44 1234567890123456", nil),
            ("19991234567", "+1 999-123-4567", nil),
            ("77012345678", "+7 701 234 5678", "KZ"),
            ("447624456789", "+44 7624 456789", "IM"),
            ("6189162123", "+61 89162123", nil),
            ("2126528812345", "+212 6528812345", nil),
            ("2622691234", "+262 2691234", "YT"),
            ("247123", "+247 123", "AC"),
            ("80012345678", "+800 1234 5678", "001"),
            ("8701234567", "+870 1234567", "001"),
            ("97912345678", "+979 12345678", "001"),
            ("882123456789", "+882 123456789", "001"),
        ])
    }

    func testRejectedText() {
        let rejected = [
            "", "+", "1", "12", "71",
            "441", "abc", "ext 5", "0", "0123456789",
            "999123456", "2101234567", "4412345678901234567", "7999123456\u{301}7", "7999\u{1F4DE}1234567",
            "7999:1234567", "7999+1234567", "7999\n1234567", "14155552671;ext=12345678", "14155552671 y: 5",
            "7999\u{1F4DE}/x", "tel:4155552671;phone-context=1", "14155552671 x12345678", "442", "3911234567890123456",
        ]
        for text in rejected { XCTAssertNil(PhoneNumber(text), text) }
    }

    func testTextLongerThanTheLimitIsRejected() {
        XCTAssertEqual(PhoneNumber("14155552671" + String(repeating: " ", count: 238))?.international, "+1 415-555-2671")
        XCTAssertNil(PhoneNumber("14155552671" + String(repeating: " ", count: 239)))
    }

    func testLongPunctuationIsReadInTime() {
        let start = Date()
        for filler in [",", " ", "-", " ,", "x ", ", x", "1-", "1,", "/ ", "12345678"] {
            let text = "1234567" + String(repeating: filler, count: 120 / filler.count) + String(repeating: " ", count: 110)
            for tail in ["", "z", "#", "1", "z1"] { _ = PhoneNumber(text + tail) }
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    func testTheCountryThatWasUsedLastIsReadOnce() {
        for code in phoneNumberTable.keys.sorted() {
            let plan = PhoneNumberPlan.plan(for: code)
            XCTAssertNotNil(plan)
            XCTAssertTrue(PhoneNumberPlan.plan(for: code) === plan, "+\(code)")
        }
    }
}
