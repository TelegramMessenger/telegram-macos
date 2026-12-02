import Cocoa
import XCTest
import InputView
import TGUIKit
@testable import InputTextView

final class InteractiveTextViewTests: XCTestCase {
    func testInteractiveTextLabelSkipsEmbeddedIconPlaceholders() {
        let text = NSMutableAttributedString(string: "🤡 Gift Stars to Friends")
        text.addAttribute(TextInputAttributes.embedded, value: NSNull(), range: NSMakeRange(0, ("🤡" as NSString).length))
        let view = InteractiveTextView()
        view.set(text: TextViewLayout(text), context: nil)
        XCTAssertEqual(view.accessibilityDefaultLabel, "Gift Stars to Friends")
    }
}
