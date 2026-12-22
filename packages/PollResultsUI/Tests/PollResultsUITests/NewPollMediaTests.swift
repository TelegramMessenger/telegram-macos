import XCTest
import Postbox
import TelegramCore
@testable import PollResultsUI

final class NewPollMediaTests: XCTestCase {
    func testLocationChangesWhenItsThumbnailLoads() {
        let map = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)
        let pending = NewPollMedia.location(map, hasThumbnail: false)
        let loaded = NewPollMedia.location(map, hasThumbnail: true)
        XCTAssertFalse(pending.hasThumbnail)
        XCTAssertTrue(loaded.hasThumbnail)
        XCTAssertNotEqual(pending, loaded)
        XCTAssertEqual(loaded, .location(map, hasThumbnail: true))
        XCTAssertTrue(loaded.media.isEqual(to: map))
        XCTAssertFalse(NewPollMedia.cloud(map).hasThumbnail)
    }
}
