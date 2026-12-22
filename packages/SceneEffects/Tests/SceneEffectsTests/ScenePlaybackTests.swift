import XCTest
import SceneSimulation

final class ScenePlaybackTests: XCTestCase {
    func testLatestContentWinsBeforeLayout() {
        var playback = ScenePlayback<Int>()
        XCTAssertFalse(playback.set(1))
        XCTAssertFalse(playback.set(2))
        XCTAssertFalse(playback.resize(CGSize(width: 10, height: 0)))
        XCTAssertTrue(playback.resize(CGSize(width: 10, height: 20)))
        XCTAssertEqual(playback.content, 2)
        XCTAssertFalse(playback.resize(CGSize(width: 10, height: 20)))
        XCTAssertTrue(playback.resize(CGSize(width: 20, height: 20)))
    }

    func testLayoutBeforeLoadAndReattachment() {
        var playback = ScenePlayback<Int>()
        let size = CGSize(width: 32, height: 32)
        XCTAssertTrue(playback.resize(size))
        XCTAssertTrue(playback.set(1))
        XCTAssertTrue(playback.set(nil))
        XCTAssertNil(playback.content)
        XCTAssertFalse(playback.resize(.zero))
        XCTAssertFalse(playback.set(3))
        XCTAssertTrue(playback.resize(size))
        XCTAssertEqual(playback.content, 3)
    }
}
