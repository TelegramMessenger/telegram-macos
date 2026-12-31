import XCTest
import RichTextPasteCore

final class PastedTextTests: XCTestCase {
    func testALinkThatRepeatsItsLabelIsPlainText() {
        for (label, url) in [
            ("https://example.com", "https://example.com"),
            ("https://example.com", "https://example.com/"),
            ("example.com", "https://example.com"),
            ("example.com", "http://example.com/"),
            ("user@example.com", "MAILTO:user@example.com"),
            ("https://example.com/привет", "https://example.com/%D0%BF%D1%80%D0%B8%D0%B2%D0%B5%D1%82"),
            ("  https://example.com  ", "https://example.com"),
        ] {
            let pasted = PastedText(runs: [.init(text: label, link: url)])
            XCTAssertEqual(pasted.text, label)
            XCTAssertEqual(pasted.styles, [], "\(label) \(url)")
        }
        for (label, url) in [
            ("http://example.com", "https://example.com"),
            ("Example", "https://example.com"),
            (" ", "https://example.com"),
            ("https://example.com", ""),
            ("example.com", "https://example.com/%"),
            ("https://example.org/cafe\u{301}", "https://example.org/caf%C3%A9"),
        ] {
            XCTAssertEqual(PastedText(runs: [.init(text: label, link: url)]).styles, [.url(0 ..< label.utf16.count, url)], "\(label) \(url)")
        }
    }

    func testOuterNewlinesAreTrimmedAndRangesFollow() {
        let pasted = PastedText(runs: [
            .init(text: "\r\n\n", isBold: true), .init(text: "\u{2028}a\nb", isItalic: true), .init(text: "c\u{85}", isBold: true), .init(text: "\n\u{2029}\n", underline: 1),
        ])
        XCTAssertEqual(pasted.text, "a\nbc")
        XCTAssertEqual(pasted.styles, [.italic(0 ..< 3), .bold(3 ..< 4)])
    }

    func testRangesCountUTF16Units() {
        let pasted = PastedText(runs: [.init(text: "мир 👨‍👩‍👧 "), .init(text: "😀", isMonospaced: true, underline: 1), .init(text: "e\u{301}", isBold: true)])
        XCTAssertEqual(pasted.text, "мир 👨‍👩‍👧 😀e\u{301}")
        XCTAssertEqual(pasted.styles, [.code(13 ..< 15), .underline(13 ..< 15), .bold(15 ..< 17)])
    }

    func testMonospacedTextIgnoresBoldAndItalic() {
        XCTAssertEqual(PastedText(runs: [.init(text: "a", isBold: true, isItalic: true, isMonospaced: true)]).styles, [.code(0 ..< 1)])
        XCTAssertEqual(PastedText(runs: [.init(text: "a", isBold: true, isItalic: true)]).styles, [.bold(0 ..< 1), .italic(0 ..< 1)])
    }

    func testNeighbouringRunsOfOneLinkAreJoinedBeforeTheLabelCheck() {
        let same = PastedText(runs: [.init(text: "tele", link: "https://telegram.org/"), .init(text: "gram.org", isBold: true, link: "https://telegram.org/")])
        XCTAssertEqual(same.styles, [.bold(4 ..< 12)])
        let named = PastedText(runs: [.init(text: "our ", link: "https://telegram.org"), .init(text: "site", isItalic: true, link: "https://telegram.org"), .init(text: "x", link: "tg://settings")])
        XCTAssertEqual(named.styles, [.italic(4 ..< 8), .url(0 ..< 8, "https://telegram.org"), .url(8 ..< 9, "tg://settings")])
        let apart = PastedText(runs: [.init(text: "a", link: "https://telegram.org"), .init(text: " "), .init(text: "b", link: "https://telegram.org")])
        XCTAssertEqual(apart.styles, [.url(0 ..< 1, "https://telegram.org"), .url(2 ..< 3, "https://telegram.org")])
    }

    func testCanonicallyEquivalentPathsKeepTheirOriginalLinkTargets() {
        let first = "https://example.org/café", second = "https://example.org/cafe\u{301}"
        let distinct = PastedText(runs: [.init(text: "😀", link: first), .init(text: "b", link: second)])
        XCTAssertEqual(distinct.styles, [.url(0 ..< 2, first), .url(2 ..< 3, second)])
        let targets = distinct.styles.compactMap { style -> [UInt8]? in
            guard case let .url(_, url) = style else { return nil }
            return Array(url.utf8)
        }
        XCTAssertEqual(targets, [Array(first.utf8), Array(second.utf8)])
    }

    func testZeroLineStylesAreNotFormatting() {
        XCTAssertEqual(PastedText(runs: [.init(text: "a", underline: 0, strikethrough: 0), .init(text: "b", underline: 9, strikethrough: 1)]).styles, [.strikethrough(1 ..< 2), .underline(1 ..< 2)])
    }

    func testAttachmentsKeepTheirOrder() {
        let first = PastedTextAttachment(data: Data([1]), filename: "a.png"), second = PastedTextAttachment(data: Data([2]), filename: "b.png")
        let pasted = PastedText(runs: [.init(text: "\n"), .init(text: "\u{fffc}", attachment: first), .init(text: "text"), .init(text: "\u{fffc}", attachment: second)])
        XCTAssertEqual(pasted.text, "\u{fffc}text\u{fffc}")
        XCTAssertEqual(pasted.attachments, [first, second])
    }

    func testOnlyNewlinesLeaveNothing() {
        for runs in [[], [PastedTextRun(text: "")], [.init(text: "\n", isBold: true), .init(text: "\r\n", link: "https://telegram.org")]] {
            let pasted = PastedText(runs: runs)
            XCTAssertEqual(pasted.text, "")
            XCTAssertEqual(pasted.styles, [])
        }
    }
}
