import XCTest
import AppKit
import LoomAppKit; import Colors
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

    func testColorsSerializeAsEightDigitHex() {
        XCTAssertEqual(PlatformColor(0xff0000, 1).storyInputHex, "#ff0000ff")
        XCTAssertEqual(PlatformColor(0x000000, 0.6).storyInputHex, "#00000099")
    }
}
