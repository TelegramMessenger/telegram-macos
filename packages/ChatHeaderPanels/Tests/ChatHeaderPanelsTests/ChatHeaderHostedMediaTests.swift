import LoomAppKit
import XCTest
@testable import ChatHeaderPanels

final class ChatHeaderHostedMediaTests: XCTestCase {
    func testReplacedMediaStopsAndTheNextInheritsPlayback() {
        let slot = HeaderMediaSlot(), first = LoomHostedArtwork(), second = LoomHostedArtwork()
        slot.replace(first, animated: false)
        XCTAssertFalse(first.isPlayable)
        slot.setPlayable(true)
        XCTAssertTrue(first.isPlayable)
        slot.replace(second, animated: false)
        XCTAssertFalse(first.isPlayable)
        XCTAssertTrue(second.isPlayable)
        XCTAssertTrue(second.layer.superlayer === slot.layer)
        slot.replace(nil, animated: false)
        XCTAssertFalse(second.isPlayable)
        XCTAssertNil(slot.content)
    }
}
