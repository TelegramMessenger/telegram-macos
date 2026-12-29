import XCTest
@testable import ChatHeaderPanels
@testable import InlineStickerLayer

final class ChatHeaderHostedMediaTests: XCTestCase {
    func testReplacedMediaStopsAndTheNextInheritsPlayback() {
        let slot = HeaderMediaSlot(), first = PremiumStatusLayer(), second = PremiumStatusLayer()
        slot.replace(first)
        XCTAssertFalse(first.isPlayable)
        slot.setPlayable(true)
        XCTAssertTrue(first.isPlayable)
        slot.replace(second)
        XCTAssertFalse(first.isPlayable)
        XCTAssertTrue(second.isPlayable)
        XCTAssertTrue(second.layer.superlayer === slot.layer)
        slot.replace(nil)
        XCTAssertFalse(second.isPlayable)
        XCTAssertNil(slot.content)
    }
}
