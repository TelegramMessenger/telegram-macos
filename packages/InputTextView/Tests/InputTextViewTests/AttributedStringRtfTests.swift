import Cocoa
import XCTest
import InputView
import TGUIKit
@testable import InputTextView

final class AttributedStringRtfTests: XCTestCase {
    func testSelfReferentialLinkNormalization() {
        XCTAssertTrue(rtfLinkIsSelfReferential(text: "https://example.com", url: "https://example.com"))
        XCTAssertTrue(rtfLinkIsSelfReferential(text: "https://example.com", url: "https://example.com/"))
        XCTAssertTrue(rtfLinkIsSelfReferential(text: "example.com", url: "https://example.com"))
        XCTAssertTrue(rtfLinkIsSelfReferential(text: "example.com", url: "http://example.com/"))
        XCTAssertTrue(rtfLinkIsSelfReferential(text: "user@example.com", url: "MAILTO:user@example.com"))
        XCTAssertTrue(rtfLinkIsSelfReferential(text: "https://example.com/привет", url: "https://example.com/%D0%BF%D1%80%D0%B8%D0%B2%D0%B5%D1%82"))
        XCTAssertTrue(rtfLinkIsSelfReferential(text: "  https://example.com  ", url: "https://example.com"))

        XCTAssertFalse(rtfLinkIsSelfReferential(text: "http://example.com", url: "https://example.com"))
        XCTAssertFalse(rtfLinkIsSelfReferential(text: "Example", url: "https://example.com"))
        XCTAssertFalse(rtfLinkIsSelfReferential(text: "", url: "https://example.com"))
        XCTAssertFalse(rtfLinkIsSelfReferential(text: "https://example.com", url: ""))
    }

    func testApplyRtfStripsSelfReferentialLinkAndKeepsLabeledLink() {
        let input = NSMutableAttributedString(string: "https://example.com and click")
        input.addAttribute(.link, value: "https://example.com/", range: NSRange(location: 0, length: 19))
        input.addAttribute(.link, value: "https://telegram.org", range: NSRange(location: 24, length: 5))

        let (result, attachments) = input.applyRtf()
        XCTAssertTrue(attachments.isEmpty)
        XCTAssertNil(result.attribute(TextInputAttributes.textUrl, at: 0, effectiveRange: nil))
        XCTAssertNil(result.attribute(.link, at: 0, effectiveRange: nil))

        let kept = result.attribute(TextInputAttributes.textUrl, at: 24, effectiveRange: nil) as? TextInputTextUrlAttribute
        XCTAssertEqual(kept?.url, "https://telegram.org")
    }

    func testApplyRtfKeepsTabsFollowedByZero() {
        let input = NSAttributedString(string: "a\t0\t0\n\t0x01")
        let (result, _) = input.applyRtf()
        XCTAssertEqual(result.string, "a\t0\t0\n\t0x01")
    }

    func testApplyRtfKeepsStrikethroughAndUnderlineOutsideLinks() {
        let input = NSMutableAttributedString(string: "gone under link")
        input.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: 4))
        input.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 5, length: 5))
        input.addAttribute(.link, value: "https://telegram.org", range: NSRange(location: 11, length: 4))
        input.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 11, length: 4))

        let (result, _) = input.applyRtf()
        XCTAssertNotNil(result.attribute(TextInputAttributes.strikethrough, at: 0, effectiveRange: nil))
        XCTAssertNil(result.attribute(TextInputAttributes.underline, at: 0, effectiveRange: nil))
        XCTAssertNotNil(result.attribute(TextInputAttributes.underline, at: 5, effectiveRange: nil))
        XCTAssertNil(result.attribute(TextInputAttributes.strikethrough, at: 5, effectiveRange: nil))
        XCTAssertNil(result.attribute(TextInputAttributes.underline, at: 11, effectiveRange: nil))
        XCTAssertNotNil(result.attribute(TextInputAttributes.textUrl, at: 11, effectiveRange: nil))
        XCTAssertNil(result.attribute(.strikethroughStyle, at: 0, effectiveRange: nil))
        XCTAssertNil(result.attribute(.underlineStyle, at: 5, effectiveRange: nil))
    }
}
