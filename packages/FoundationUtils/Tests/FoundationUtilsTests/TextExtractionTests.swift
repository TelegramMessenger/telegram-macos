import FoundationUtils
import XCTest

final class TextExtractionTests: XCTestCase {
    private let url = "https://example.org/article"

    func testMessageTextPreservesEncodedAnchor() {
        for (anchor, expected) in [
            ("overview", "overview"),
            ("part%202", "part%202"),
            ("section%3A2", "section%3A2"),
            ("%D0%93%D0%BB%D0%B0%D0%B2%D0%B0", "%D0%93%D0%BB%D0%B0%D0%B2%D0%B0"),
            ("Глава", "%D0%93%D0%BB%D0%B0%D0%B2%D0%B0"),
            ("part%2520two", "part%2520two"),
        ] {
            XCTAssertEqual(extractAnchor(from: "Read \(url)#\(anchor).", matching: url), expected, anchor)
        }
    }

    func testAddressesWithOtherAlphabetsKeepTheirAnchor() {
        for address in ["https://ru.wikipedia.org/wiki/Москва", "https://пример.рф/статья", "https://example.org/a%20b"] {
            XCTAssertEqual(extractAnchor(from: "Read \(address)#overview", matching: address), "overview", address)
        }
    }

    func testMissingAndMalformedAnchors() {
        XCTAssertNil(extractAnchor(from: "Read \(url)#", matching: url))
        XCTAssertNil(extractAnchor(from: "Read \(url)#part%ZZ", matching: url))
        XCTAssertNil(extractAnchor(from: "Read \(url)", matching: url))
        XCTAssertNil(extractAnchor(from: "Read https://example.org/other#overview", matching: url))
    }

    func testExactLinkPreservesPeriodWithoutSentencePunctuation() {
        let prefix = "Read 👋 "
        let link = url + "#section.2"
        let text = prefix + link + ". Next"
        let range = prefix.utf16.count ..< (prefix.utf16.count + link.utf16.count)
        XCTAssertEqual(extractAnchor(from: text, matching: url, links: [(range, nil)]), "section.2")

        let plain = url + "#overview"
        XCTAssertEqual(extractAnchor(from: plain + ".", matching: url, links: [(0 ..< plain.utf16.count, nil)]), "overview")
        XCTAssertEqual(extractAnchor(from: plain + ".", matching: url), "overview")
    }

    func testExactLinksMatchTheChosenArticleInTextOrder() {
        let other = "https://example.org/article-other#wrong"
        let first = url + "#first"
        let second = url + "#second"
        let text = [other, first, second].joined(separator: " ")
        let firstStart = other.utf16.count + 1
        let secondStart = firstStart + first.utf16.count + 1
        let links: [(Range<Int>, String?)] = [
            (secondStart ..< text.utf16.count, nil),
            (0 ..< other.utf16.count, nil),
            (firstStart ..< (firstStart + first.utf16.count), nil),
        ]
        XCTAssertEqual(extractAnchor(from: text, matching: url, links: links), "first")

        let containing = "https://example.net/?url=" + url + "#wrong"
        XCTAssertNil(extractAnchor(from: containing, matching: url, links: [(0 ..< containing.utf16.count, nil)]))
        XCTAssertNil(extractAnchor(from: url + " " + second, matching: url, links: [
            (0 ..< url.utf16.count, nil),
            ((url.utf16.count + 1) ..< (url.utf16.count + 1 + second.utf16.count), nil),
        ]))
    }

    func testFallsBackOnlyOutsideValidatedLinkEntities() {
        let other = "https://example.net/"
        let prefix = "Read " + url + "#overview or "
        let label = "click here"
        let text = prefix + label
        XCTAssertEqual(extractAnchor(from: text, matching: url, links: [
            (prefix.utf16.count ..< text.utf16.count, other),
        ]), "overview")

        let hidden = url + "#wrong"
        let gap = " then "
        let start = hidden.utf16.count + gap.utf16.count
        let mixed = hidden + gap + url + "#right"
        XCTAssertEqual(extractAnchor(from: mixed, matching: url, links: [
            (0 ..< hidden.utf16.count, other),
            ((hidden.utf16.count - 1) ..< start, other),
        ]), "right")
        XCTAssertNil(extractAnchor(from: hidden, matching: url, links: [(0 ..< hidden.utf16.count, other)]))

        let plain = url + "#overview"
        XCTAssertEqual(extractAnchor(from: plain, matching: url, links: [(0 ..< 500, other)]), "overview")
        XCTAssertNil(extractAnchor(from: plain + " " + url, matching: url, links: [
            ((plain.utf16.count + 1) ..< (plain.utf16.count + 1 + url.utf16.count), nil),
        ]))
    }

    func testTextLinkAndOnePercentDecode() {
        let text = "👋 Read"
        let range = 3 ..< text.utf16.count
        let encoded = extractAnchor(from: text, matching: url, links: [(range, url + "#part%2520two")])
        XCTAssertEqual(encoded, "part%2520two")
        XCTAssertEqual(encoded?.removingPercentEncoding, "part%20two")

        XCTAssertEqual(extractAnchor(from: text, matching: url, links: [(range, url + "#part#two")]), "part%23two")
        XCTAssertNil(extractAnchor(from: text, matching: url, links: [(range, url + "#")]))
        XCTAssertNil(extractAnchor(from: text, matching: url, links: [(range, url + "#part%ZZ")]))
        XCTAssertNil(extractAnchor(from: text, matching: url, links: [(1 ..< 2, url + "#wrong")]))
        XCTAssertNil(extractAnchor(from: text, matching: url, links: [(0 ..< 500, url + "#wrong")]))

        XCTAssertEqual(extractAnchor(from: text, matching: url + "#part%202"), "part%202")
        XCTAssertNil(extractAnchor(from: text, matching: "http://[invalid#part"))
        XCTAssertNil(extractAnchor(from: text, matching: "#part"))
    }
}
