import SwiftSignalKit
import XCTest
@testable import TelegramMedia

final class PlaybackSoundTests: XCTestCase {
    private func makePlayer(_ source: StubPlayerSource, sound: Bool = false) -> ChunkMediaPlayerV2 {
        ChunkMediaPlayerV2(params: .init(useV2Reader: true), source: .custom(source), video: true, enableSound: sound, playerSurface: .init())
    }

    private func playToEnd(sound: Bool = false) -> (StubPlayerSource, ChunkMediaPlayerV2) {
        let source = StubPlayerSource(), player = makePlayer(source, sound: sound), ended = expectation(description: "end")
        player.actionAtEnd = .action { ended.fulfill() }
        player.seek(timestamp: 30, play: true)
        wait(for: [ended], timeout: 3)
        source.seeks.removeAll(); source.playingPositions.removeAll()
        return (source, player)
    }

    func testPausedEmptyPlaylistUsesIdleUpdatesAndRespondsImmediately() {
        let source = StubPlayerSource(usePipe: true), player = makePlayer(source)
        source.parts.putNext(.init(duration: 30, content: .parts([]))); player.pause()
        let initial = source.updateCount
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        XCTAssertLessThanOrEqual(source.updateCount - initial, 4)
        let idle = source.updateCount
        source.parts.putNext(.init(duration: 60, content: .parts([])))
        XCTAssertGreaterThan(source.updateCount, idle); XCTAssertTrue(source.playingPositions.isEmpty)
        player.play(); XCTAssertEqual(source.playingPositions.first, 0); player.pause()
    }

    func testScrubbingAfterPlaybackEnds() {
        for toggle in [false, true] {
            let (source, player) = playToEnd()
            player.seek(timestamp: 5, play: false)
            if toggle { player.togglePlayPause(faded: false) } else { player.play() }
            XCTAssertEqual(source.seeks.map(\.position), [5]); XCTAssertEqual(source.playingPositions.first, 5)
            player.pause()
        }
    }

    func testTimecodeAndFirstSeekBeforePartsArrive() {
        for waiting in [true, false] {
            let source = StubPlayerSource(usePipe: waiting), player = makePlayer(source, sound: true)
            if !waiting { player.seek(timestamp: 4, play: false); source.seeks.removeAll() }
            player.seek(timestamp: 7, play: true)
            if waiting { source.parts.putNext(.init(duration: 30, content: .parts([]))) }
            XCTAssertEqual(source.seeks.map(\.position), [7]); XCTAssertEqual(source.playingPositions.first, 7)
            XCTAssertTrue(source.playingPositions.allSatisfy { $0 == 7 }); player.pause()
        }
        let source = StubPlayerSource(usePipe: true), player = makePlayer(source)
        player.seek(timestamp: 7, play: false)
        source.parts.putNext(.init(duration: 30, content: .parts([])))
        XCTAssertEqual(source.seeks.map(\.id), [1]); XCTAssertEqual(source.seeks.map(\.position), [7])
        XCTAssertEqual(source.lastSeekTimestamp, 7); XCTAssertEqual(source.lastPosition, 7); player.pause()
    }
}
