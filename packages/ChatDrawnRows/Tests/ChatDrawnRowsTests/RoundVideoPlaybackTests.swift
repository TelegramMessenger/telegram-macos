@testable import ChatDrawnRows
import XCTest

final class RoundVideoPlaybackTests: XCTestCase {
    private final class Clock {}
    private typealias Playback = RoundVideoPlayback<String>

    func testAttachReplaceAndDetachResetTheSameVideo() {
        let clock = Clock()
        let silent = Playback(data: "a", clock: nil, playable: true, autoplay: true)
        let synced = Playback(data: "a", clock: clock, playable: true, autoplay: false)
        let replacement = Playback(data: "a", clock: Clock(), playable: true, autoplay: false)
        XCTAssertTrue(synced.needsReset(after: silent, forced: false))
        XCTAssertTrue(replacement.needsReset(after: synced, forced: false))
        XCTAssertTrue(silent.needsReset(after: synced, forced: false))
        XCTAssertFalse(silent.needsReset(after: silent, forced: true))
    }

    func testSeekOnlyResetsAnExistingClockForUnchangedData() {
        let clock = Clock()
        let first = Playback(data: "a", clock: clock, playable: true, autoplay: true)
        let repeated = Playback(data: "a", clock: clock, playable: true, autoplay: true)
        let changed = Playback(data: "b", clock: clock, playable: true, autoplay: true)
        let empty = Playback(data: nil, clock: clock, playable: true, autoplay: true)
        XCTAssertFalse(first.needsReset(after: nil, forced: true))
        XCTAssertFalse(repeated.needsReset(after: first, forced: false))
        XCTAssertTrue(repeated.needsReset(after: first, forced: true))
        XCTAssertFalse(changed.needsReset(after: first, forced: true))
        XCTAssertFalse(empty.needsReset(after: first, forced: true))
        XCTAssertFalse(first.needsReset(after: empty, forced: true))
    }

    func testVisibilityAndAudioTakePrecedenceOverAutoplay() {
        func unexpected() -> Bool {
            XCTFail("Autoplay should not be queried")
            return false
        }
        XCTAssertNil(Playback(data: "a", clock: nil, playable: false, autoplay: unexpected()).data)
        XCTAssertNil(Playback(data: "a", clock: Clock(), playable: false, autoplay: true).data)
        XCTAssertEqual(Playback(data: "a", clock: Clock(), playable: true, autoplay: unexpected()).data, "a")
        XCTAssertNil(Playback(data: "a", clock: nil, playable: true, autoplay: false).data)
        XCTAssertEqual(Playback(data: "a", clock: nil, playable: true, autoplay: true).data, "a")
    }
}
