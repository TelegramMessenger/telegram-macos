import XCTest
import AppKit
import TGUIKit

final class MarkdownLinearTimeTests: XCTestCase {
    private let attributes = MarkdownAttributes(
        body: MarkdownAttributeSet(font: .systemFont(ofSize: 13), textColor: .black),
        bold: MarkdownAttributeSet(font: .boldSystemFont(ofSize: 13), textColor: .black),
        link: MarkdownAttributeSet(font: .systemFont(ofSize: 13), textColor: .blue),
        linkAttribute: { contents in (NSAttributedString.Key.link.rawValue, contents) }
    )

    private func alertText(_ template: String) -> NSMutableAttributedString {
        let parsed = parseMarkdownIntoAttributedString(template, attributes: attributes).mutableCopy() as! NSMutableAttributedString
        parsed.detectBoldColorInString(with: .boldSystemFont(ofSize: 13))
        return parsed
    }

    func testUnmatchedBracketsAfterBoldCompleteQuickly() {
        let fileName = "**" + String(repeating: "[", count: 100_000)
        let start = CFAbsoluteTimeGetCurrent()
        let result = alertText("Download **\(fileName)** (1 MB)?")
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        XCTAssertLessThan(elapsed, 0.5, "100k unmatched brackets took \(elapsed)s")
        XCTAssertEqual(result.string, "Download  (1 MB)?")
    }

    func testUnclosedLinkTargetsCompleteQuickly() {
        let hostile = String(repeating: "[a](", count: 25_000)
        let start = CFAbsoluteTimeGetCurrent()
        let result = alertText(hostile)
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        XCTAssertLessThan(elapsed, 0.5, "25k unclosed link targets took \(elapsed)s")
        XCTAssertEqual(result.length, 75_000)
    }

    func testManyBoldMarkersCompleteQuickly() {
        let hostile = String(repeating: "**", count: 50_000) + "x" + String(repeating: "*", count: 3)
        let start = CFAbsoluteTimeGetCurrent()
        let result = alertText(hostile)
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        XCTAssertLessThan(elapsed, 0.5, "50k bold markers took \(elapsed)s")
        XCTAssertEqual(result.string, "x*")
    }

    func testLinkAndBoldOutputIsUnchanged() {
        let cases: [(String, String)] = [
            ("a[b[c](d)e[f", "ab[cef"),
            ("[x](y) **bold** [z]", "x bold z]"),
            ("\\[a\\](b) [c\\]d](e\\)f)g", "\\a](b) [c]dg"),
            ("****a***", "a*"),
            ("[a](", "a]("),
            ("**[a](b)**", "a"),
        ]
        for (template, expected) in cases {
            XCTAssertEqual(alertText(template).string, expected, template)
        }
        let linked = alertText("open [site](https://a.b/c) now")
        XCTAssertEqual(linked.attribute(.link, at: 5, effectiveRange: nil) as? String, "https://a.b/c")
        let bolded = alertText("say **hi** there")
        XCTAssertEqual((bolded.attribute(.font, at: 4, effectiveRange: nil) as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold), true)
        XCTAssertEqual((bolded.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold), false)
    }
}
