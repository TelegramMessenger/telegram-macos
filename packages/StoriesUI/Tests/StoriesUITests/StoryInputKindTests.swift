import XCTest
import Colors
import UITestSupport
@testable import StoriesUI

final class StoryInputKindTests: XCTestCase {
    func testEveryInputKindKeepsItsDocumentTag() {
        let cases: [(StoryInputKind, String)] = [
            (.liveStream, "live"), (.bot, "bot"), (.channel, "channel"), (.reply, "reply"),
            (.unavailable, "unavailable"), (.premiumRequired, "premium"), (.mine, "mine"),
        ]
        for (kind, tag) in cases {
            XCTAssertEqual(kind.rawValue, tag)
        }
    }

    func testALongReplyKeepsItsLastLineVisibleOnceTheFieldStopsGrowing() {
        let size = CGSize(width: 241, height: 216)
        _ = TestWindow.make(size)
        let field = StoryInputField()
        field.textView.scrollView.frame = CGRect(origin: .zero, size: size)
        for lines in [20, 40] {
            field.textView.set(.init(inputText: String(repeating: "line\n", count: lines)))
            field.textView.setToEnd()
            field.textHeight = field.measuredHeight(width: size.width)
            XCTAssertEqual(field.textView.view.shownRect.maxY, field.textHeight, accuracy: 24)
        }
    }

    func testColorsSerializeAsEightDigitHex() {
        XCTAssertEqual(PlatformColor(0xff0000, 1).storyInputHex, "#ff0000ff")
        XCTAssertEqual(PlatformColor(0x000000, 0.6).storyInputHex, "#00000099")
    }
}
