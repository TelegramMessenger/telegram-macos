import AppWiring
import FeatureNavigation
import Postbox
import TelegramEngineBackend
import XCTest

final class PeerPickerTests: XCTestCase {
    private let hidden = PeerId(1), open = PeerId(2)

    func testThePickerLeavesOutHiddenChats() {
        let picker = PeerPickerVisibility(FeatureHiddenChatsVisibility(hiddenPeerIds: [hidden], privatePeerIds: nil))

        XCTAssertFalse(picker.isPrivate)
        XCTAssertEqual(picker.hiddenPeerIds, [hidden])
        XCTAssertFalse(picker.allowsActivity(hidden))
        XCTAssertTrue(picker.allowsActivity(open))
    }

    func testTheHiddenSpaceShowsItsOwnChats() {
        let picker = PeerPickerVisibility(FeatureHiddenChatsVisibility(hiddenPeerIds: [hidden], privatePeerIds: [hidden]))

        XCTAssertTrue(picker.isPrivate)
        XCTAssertTrue(picker.allowsActivity(hidden))
    }
}
