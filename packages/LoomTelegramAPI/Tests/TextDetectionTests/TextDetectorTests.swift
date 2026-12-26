import XCTest
@testable import TextDetection

final class TextDetectorTests: XCTestCase {
    func testDetectsLinks() {
        let text = "😀 see https://example.com/+14155552671 or call +1 415 555 2671, then example.org"
        let found = TextDetector.links(in: text)
        XCTAssertEqual(found.map(\.range), [7 ..< 39, 70 ..< 81])
        XCTAssertEqual(found.first?.url, "https://example.com/+14155552671")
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
            XCTAssertEqual(TextDetector.links(in: written).first?.url?.replacingOccurrences(of: "http://example", with: "https://example"), address)
            #endif
        }
    }

    func testRangesCountUTF16UnitsInEveryScript() {
        for before in ["", "Смотри ", "中文 ", "😀👩🏽‍💻 ", "e\u{301} "] {
            let start = before.utf16.count
            XCTAssertEqual(TextDetector.links(in: before + "https://example.com").map(\.range), [start ..< start + 19], before)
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
            XCTAssertEqual(TextDetector.links(in: text), [], text)
        }
        for text in ["example.com", "пример.рф", "http://a", "mailto:a@b.com", "tel:123", "It rains. See telegram.org"] {
            XCTAssertTrue(TextDetector.mayHoldLink(text), text)
            XCTAssertNotNil(TextDetector.firstLink(in: text), text)
        }
    }

    func testASearchThatIsStoppedKeepsEveryMatchSoFar() throws {
        let text = String(repeating: "See https://example.com/docs or write to me@example.com.\n", count: 3) + "Some words before example.com"
        let detector = try NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        var matchesAfterCall: [Int] = []
        detector.enumerateMatches(in: text, options: .reportProgress, range: NSRange(location: 0, length: text.utf16.count)) { result, _, _ in
            matchesAfterCall.append((matchesAfterCall.last ?? 0) + (result == nil ? 0 : 1))
        }
        let all = TextDetector.links(in: text)
        XCTAssertEqual(all.count, 7)
        XCTAssertEqual(matchesAfterCall.last, 7)

        for (earlierCalls, count) in matchesAfterCall.enumerated() {
            var remaining = earlierCalls
            let stopped = TextDetector.systemLinks(in: text) {
                remaining -= 1
                return remaining < 0
            }
            XCTAssertEqual(stopped, Array(all.prefix(count)), "\(earlierCalls)")
        }
    }
    #endif
}
