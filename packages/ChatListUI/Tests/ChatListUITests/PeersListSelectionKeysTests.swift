@testable import ChatListUI
import PlatformServices
import XCTest

final class PeersListSelectionKeysTests: XCTestCase {
    func testControlPageKeysStepThroughChatsOffTheMac() {
        let keys = peerListSelectionKeys(searchesPeople: false)
        XCTAssertEqual(keys.first { $0.key == .UpArrow && $0.modifiers == .option }?.direction, -1)
        XCTAssertEqual(keys.first { $0.key == .DownArrow && $0.modifiers == .option }?.direction, 1)
        let pageUp = keys.first { $0.key == .PageUp && $0.modifiers == .command }, pageDown = keys.first { $0.key == .PageDown && $0.modifiers == .command }
        #if os(macOS)
        XCTAssertNil(pageUp)
        XCTAssertNil(pageDown)
        #else
        XCTAssertEqual(pageUp?.direction, -1)
        XCTAssertEqual(pageDown?.direction, 1)
        XCTAssertEqual(pageUp?.wraps, true)
        #endif
        XCTAssertFalse(keys.contains { ($0.key == .PageUp || $0.key == .PageDown) && $0.modifiers.isEmpty })
    }
}
