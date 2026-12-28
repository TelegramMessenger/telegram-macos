import HiddenChats
import TelegramCore
import XCTest

final class PeerPickerTests: XCTestCase {
    private let hidden = EnginePeer.Id(1), open = EnginePeer.Id(2)

    func testThePickerLeavesOutHiddenChats() {
        let picker = HiddenChatsVisibility(hiddenPeerIds: [hidden], privatePeerIds: nil)

        XCTAssertFalse(picker.isPrivate)
        XCTAssertEqual(picker.hiddenPeerIds, [hidden])
        XCTAssertFalse(picker.allowsActivity(from: hidden))
        XCTAssertTrue(picker.allowsActivity(from: open))
    }

    func testTheHiddenSpaceShowsItsOwnChats() {
        let picker = HiddenChatsVisibility(hiddenPeerIds: [hidden], privatePeerIds: [hidden])

        XCTAssertTrue(picker.isPrivate)
        XCTAssertTrue(picker.allowsActivity(from: hidden))
    }
}
