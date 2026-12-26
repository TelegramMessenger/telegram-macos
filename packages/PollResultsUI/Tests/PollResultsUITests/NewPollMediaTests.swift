import XCTest
import LoomCore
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

    func testNewTasksOfAChecklistGetIdsThatNobodyUses() {
        let tasks: [Value] = [["text": "Pack", "taskId": 3], ["text": "Tickets"], ["text": "Water", "taskId": 9]]
        XCTAssertEqual(ChecklistScreen.items(tasks, used: [], appends: false).map(\.id), [1, 2, 3])
        XCTAssertEqual(ChecklistScreen.items(tasks, used: [3, 5], appends: false).map(\.id), [3, 6, 7])
        XCTAssertEqual(ChecklistScreen.items(tasks, used: [3, 5], appends: true).map(\.id), [6, 7, 8])
        XCTAssertEqual(ChecklistScreen.items([["text": "Pack"]], used: [.max], appends: true).map(\.id), [1])
    }
}
