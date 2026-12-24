import Colors
import Foundation
import LoomCore
import PlatformServices
import XCTest
@testable import InputView

final class PortableComposerTests: XCTestCase {
    func testOnlyAnEqualAttributeIsLeftInPlace() {
        XCTAssertTrue(isSameAttribute(1 as NSNumber, 1 as NSNumber))
        XCTAssertFalse(isSameAttribute(1 as NSNumber, 0 as NSNumber))
        XCTAssertFalse(isSameAttribute(1 as NSNumber, nil))
        XCTAssertFalse(isSameAttribute(1 as NSNumber, "1"))
        let red = LoomColor(red: 1, green: 0, blue: 0, alpha: 1)
        XCTAssertTrue(isSameAttribute(red, LoomColor(red: 1, green: 0, blue: 0, alpha: 1)))
        XCTAssertFalse(isSameAttribute(red, LoomColor(red: 0, green: 0, blue: 1, alpha: 1)))
    }

    func testCopiedQuotesKeepTheirPlacesAndCodeLosesTheQuote() {
        let text = NSMutableAttributedString(string: "one two code")
        text.addAttribute(TextInputAttributes.quote, value: TextViewBlockQuoteData(id: 1, collapsable: true), range: NSRange(location: 0, length: 3))
        text.addAttribute(TextInputAttributes.quote, value: TextViewBlockQuoteData(id: 2), range: NSRange(location: 4, length: 3))
        text.addAttribute(TextInputAttributes.quote, value: TextViewBlockQuoteData(id: 3, isCode: true), range: NSRange(location: 8, length: 4))
        XCTAssertEqual(chatTextAttributes(from: chatTextInputCopyText(text)), [.quote(0 ..< 3, true), .quote(4 ..< 7, false)])
    }

    func testFontsAndColorsAreStoredAsFoundationObjects() {
        let state = Updated_ChatTextInputState(string: "plain bold hidden", attributes: [.bold(6 ..< 10), .spoiler(11 ..< 17)])
        for isRevealed in [false, true] {
            let text = state.storageText(fontSize: 13, textColor: PlatformColor(0x112233), accentTextColor: PlatformColor(0x0000ff), spoilersRevealed: isRevealed)
            var seen = Set<NSAttributedString.Key>()
            text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, _, _ in
                for (key, value) in attributes {
                    XCTAssertTrue((value as AnyObject) is NSObject, key.rawValue)
                    seen.insert(key)
                }
            }
            XCTAssertTrue(seen.isSuperset(of: [.font, .foregroundColor, .paragraphStyle]))
            XCTAssertEqual(LoomFont.stored(text.attribute(.font, at: 0, effectiveRange: nil)), .normal(13))
            XCTAssertNotEqual(LoomFont.stored(text.attribute(.font, at: 7, effectiveRange: nil)), .normal(13))
            XCTAssertEqual(PlatformColor.attribute(text.attribute(.foregroundColor, at: 0, effectiveRange: nil)), PlatformColor(0x112233))
        }
    }

    func testExpandedTokensKeepTheirFontsAndColors() throws {
        let tokens = try InputTextTokens(pattern: NSRegularExpression(pattern: "<t>"), title: { _ in "Token" }, accessibilityLabel: { _ in nil }, expanded: { _ in "text" })
        for round in 0 ..< 300 {
            let bold = round % 7 ..< round % 7 + 9
            let state = Updated_ChatTextInputState(string: String(repeating: "a<t>\u{301} ", count: 1 + round % 20), attributes: [.bold(bold)])
            let text = state.storageText(fontSize: 13, textColor: PlatformColor(0x112233), accentTextColor: PlatformColor(0x0000ff), spoilersRevealed: false)
            let expanded = tokens.expandedText(tokens.expandedText(text))
            XCTAssertEqual(expanded.string.utf16.count, state.length + 1 + round % 20)
            expanded.enumerateAttributes(in: NSRange(location: 0, length: expanded.length)) { attributes, _, _ in
                XCTAssertNotNil(LoomFont.stored(attributes[.font]))
                XCTAssertEqual(PlatformColor.attribute(attributes[.foregroundColor]), PlatformColor(0x112233))
                XCTAssertTrue(attributes.values.allSatisfy { ($0 as AnyObject) is NSObject })
            }
        }
    }
}
