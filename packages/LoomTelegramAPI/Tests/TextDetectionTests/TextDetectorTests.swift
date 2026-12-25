import XCTest
@testable import TextDetection

final class TextDetectorTests: XCTestCase {
    func testDetectsLinksAndPhoneNumbers() {
        let text = "😀 see https://example.com/+14155552671 or call +1 415 555 2671"
        let both = TextDetector.matches(in: text, links: true, phoneNumbers: true)
        XCTAssertEqual(both.map(\.kind), [.link, .phoneNumber])
        XCTAssertEqual(both.map(\.range), [7 ..< 39, 48 ..< 63])
        XCTAssertEqual(both.map(\.url), ["https://example.com/+14155552671", nil])
        XCTAssertEqual(TextDetector.matches(in: text, links: true, phoneNumbers: false).map(\.kind), [.link])
        XCTAssertEqual(TextDetector.matches(in: text, links: false, phoneNumbers: true).map(\.range), [48 ..< 63])
        XCTAssertEqual(TextDetector.matches(in: text, links: false, phoneNumbers: false), [])
        XCTAssertEqual(TextDetector.firstLink(in: text), 7 ..< 39)
        XCTAssertNil(TextDetector.firstLink(in: "call +1 415 555 2671"))
    }

    func testFirstLinkCoversAWholeClipboardAddress() {
        for value in ["https://example.com/a?b=c", "example.com", "http://example.com"] {
            XCTAssertEqual(TextDetector.firstLink(in: value), 0 ..< value.utf16.count, value)
        }
        XCTAssertNotEqual(TextDetector.firstLink(in: "see example.com"), 0 ..< 15)
    }

    func testAddressesMatchTheSystemDetector() {
        for (written, address) in [("example.com", "https://example.com"), ("example.com/a?b=c", "https://example.com/a?b=c"), ("https://example.com", "https://example.com"),
                                   ("me@example.com", "mailto:me@example.com"), ("mailto:me@example.com", "mailto:me@example.com"),
                                   ("example.com/@me", "https://example.com/@me"), ("example.com/?u=https://a.org", "https://example.com/?u=https://a.org")] {
            XCTAssertEqual(TextDetector.address(written), address)
            #if canImport(Darwin)
            XCTAssertEqual(TextDetector.matches(in: written, links: true, phoneNumbers: false).first?.url?.replacingOccurrences(of: "http://example", with: "https://example"), address)
            #endif
        }
    }

    func testPortableMatchesKeepNumbersOutOfLinks() {
        let text = "a.com 415-555-2671 b.com/415-555-2672 +1 415 555 2673"
        let links = [NSRange(location: 19, length: 18), NSRange(location: 0, length: 5), NSRange(location: 6, length: 0)]
        let found = TextDetector.portableMatches(in: text, links: links, phoneNumbers: true)
        XCTAssertEqual(found.map(\.range), [0 ..< 5, 6 ..< 18, 19 ..< 37, 38 ..< 53])
        XCTAssertEqual(found.map(\.kind), [.link, .phoneNumber, .link, .phoneNumber])
        XCTAssertEqual(TextDetector.portableMatches(in: "+1 415 555 2671", links: [NSRange(location: 3, length: 3)], phoneNumbers: true).map(\.kind), [.link])
        XCTAssertEqual(TextDetector.portableMatches(in: text, links: links, phoneNumbers: false).count, 2)
    }

    func testRangesCountUTF16UnitsInEveryScript() {
        for before in ["", "Смотри ", "中文 ", "😀👩🏽‍💻 ", "e\u{301} "] {
            let start = before.utf16.count
            XCTAssertEqual(TextDetector.matches(in: before + "https://example.com", links: true, phoneNumbers: false).map(\.range), [start ..< start + 19], before)
            XCTAssertEqual(TextDetector.matches(in: before + "+1 415 555 0132", links: true, phoneNumbers: true).map(\.range), [start ..< start + 15], before)
        }
    }

    #if canImport(Darwin)
    func testTextWithoutALinkMarkHoldsNoLink() throws {
        let detector = try NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        func systemFinds(_ text: String) -> Bool {
            detector.firstMatch(in: text, options: [], range: NSRange(location: 0, length: text.utf16.count)) != nil
        }
        for value in Array(UInt32(0) ... 0x33FF) + Array(0xFE00 ... 0xFFFF) {
            guard let scalar = Unicode.Scalar(value) else { continue }
            autoreleasepool {
                for text in ["example\(scalar)com", "http\(scalar)//example", "name\(scalar)example\(scalar)com", "example.\(scalar)com"] where !TextDetector.mayHoldLink(text) {
                    XCTAssertFalse(systemFinds(text), "\(text.debugDescription) at \(value)")
                }
            }
        }
        for text in ["", "ok, see you at 5", "It was late. Nobody came: rain.", "Было поздно. Никто не пришёл: дождь.", "end.\ncom", "wait..", "@", "a @ b"] {
            XCTAssertEqual(TextDetector.mayHoldLink(text), text == "wait..", text)
            XCTAssertFalse(systemFinds(text), text)
            XCTAssertNil(TextDetector.firstLink(in: text), text)
            XCTAssertEqual(TextDetector.matches(in: text, links: true, phoneNumbers: false), [], text)
        }
        for text in ["example.com", "пример.рф", "http://a", "mailto:a@b.com", "tel:123", "It rains. See telegram.org"] {
            XCTAssertTrue(TextDetector.mayHoldLink(text), text)
            XCTAssertNotNil(TextDetector.firstLink(in: text), text)
        }
        XCTAssertEqual(TextDetector.matches(in: "Call +1 415 555 0132 today", links: true, phoneNumbers: true).map(\.kind), [.phoneNumber])
    }

    func testASearchThatIsStoppedKeepsEveryMatchSoFar() throws {
        let text = String(repeating: "See https://example.com/docs or call +7 999 123 45 67.\n", count: 3) + "Some words before example.com"
        let detector = try NSDataDetector(types: NSTextCheckingResult.CheckingType([.link, .phoneNumber]).rawValue)
        var matchesAfterCall: [Int] = []
        detector.enumerateMatches(in: text, options: .reportProgress, range: NSRange(location: 0, length: text.utf16.count)) { result, _, _ in
            matchesAfterCall.append((matchesAfterCall.last ?? 0) + (result == nil ? 0 : 1))
        }
        let all = TextDetector.matches(in: text, links: true, phoneNumbers: true)
        XCTAssertEqual(all.count, 7)
        XCTAssertEqual(matchesAfterCall.last, 7)

        for (earlierCalls, count) in matchesAfterCall.enumerated() {
            var remaining = earlierCalls
            let stopped = TextDetector.systemMatches(in: text, links: true, phoneNumbers: true) {
                remaining -= 1
                return remaining < 0
            }
            XCTAssertEqual(stopped, Array(all.prefix(count)), "\(earlierCalls)")
        }
    }

    func testScannerAgreesWithTheSystemDetectorOnRealNumbers() {
        for number in ["+1 415 555 2671", "+998901234567", "+7 (916) 123-45-67", "+44 20 7946 0958", "(415) 555-2671", "8 916 123 45 67", "89161234567", "020 7946 0958", "01.23.45.67.89", "+86 10 6552 9988", "+86 755 8888 8888", "+33 (0)1 23 45 67 89", "+91 (0)22 2778 2183"] {
            for text in [number, "Call \(number) today", "(\(number)), ok"] {
                XCTAssertEqual(PhoneNumberScanner.ranges(in: text), TextDetector.matches(in: text, links: false, phoneNumbers: true).map(\.range), text)
            }
        }
    }
    #endif
}
