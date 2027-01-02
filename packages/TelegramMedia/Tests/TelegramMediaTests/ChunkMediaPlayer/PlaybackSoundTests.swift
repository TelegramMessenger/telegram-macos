import XCTest
@testable import TelegramMedia

final class PlaybackSoundTests: XCTestCase {
    func testPausedEmptyPlaylistUsesIdleUpdatesAndRespondsImmediately() {
        let source = StubPlayerSource()
        let player = ChunkMediaPlayerV2(params: .init(), source: source, enableSound: false, playerSurface: .init())
        source.parts.putNext(.init(duration: 30, content: .parts([]))); player.pause()
        let initial = source.updateCount
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        XCTAssertLessThanOrEqual(source.updateCount - initial, 4)
        let idle = source.updateCount
        source.parts.putNext(.init(duration: 60, content: .parts([])))
        XCTAssertGreaterThan(source.updateCount, idle); XCTAssertTrue(source.playingPositions.isEmpty)
        player.play(); XCTAssertEqual(source.playingPositions.first, 0); player.pause()
    }
}
