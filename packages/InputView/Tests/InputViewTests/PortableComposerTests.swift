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
}
