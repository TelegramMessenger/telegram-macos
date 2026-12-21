import SwiftSignalKit
import TelegramMediaPlayer
import XCTest
@testable import TelegramMedia

final class PlaybackSoundTests: XCTestCase {
    private func makePlayer(_ source: StubPlayerSource, sound: Bool = false, muted: Bool = false) -> ChunkMediaPlayerV2 {
        ChunkMediaPlayerV2(params: .init(useV2Reader: true), source: .custom(source), video: true, enableSound: sound, soundMuted: muted, playerSurface: .init())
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

    func testSoundChangeAndScrubbingAfterPlaybackEnds() {
        for withSound in [false, true] {
            for seek in [MediaPlayerSeek.none, .automatic, .timecode(5)] {
                let (source, player) = playToEnd(sound: !withSound)
                if withSound { player.playOnceWithSound(playAndRecord: false, seek: seek) } else { player.continuePlayingWithoutSound(seek: seek) }
                let target: Double = if case let .timecode(ts) = seek { ts } else { 0 }
                XCTAssertEqual(source.seeks.map(\.position), [target]); XCTAssertEqual(source.playingPositions.first, target)
                player.pause()
            }
        }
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
            player.continuePlayingWithoutSound(seek: .timecode(7))
            if waiting { source.parts.putNext(.init(duration: 30, content: .parts([]))) }
            XCTAssertEqual(source.seeks.map(\.position), [7]); XCTAssertEqual(source.playingPositions.first, 7)
            XCTAssertTrue(source.playingPositions.allSatisfy { $0 == 7 }); player.pause()
        }
        for withSound in [false, true] {
            let source = StubPlayerSource(usePipe: true), player = makePlayer(source)
            if withSound { player.playOnceWithSound(playAndRecord: false, seek: .timecode(7)) } else { player.seek(timestamp: 7, play: false) }
            source.parts.putNext(.init(duration: 30, content: .parts([])))
            XCTAssertEqual(source.seeks.map(\.id), [1]); XCTAssertEqual(source.seeks.map(\.position), [7])
            XCTAssertEqual(source.lastSeekTimestamp, 7); XCTAssertEqual(source.lastPosition, 7); player.pause()
        }
    }

    func testEnablingSoundReopensOnceAndUnmutingDoesNotReopen() {
        for seek in [MediaPlayerSeek.none, .automatic, .start, .timecode(0)] {
            let source = StubPlayerSource(), player = makePlayer(source); player.pause()
            XCTAssertEqual(source.seeks.map(\.position), [0])
            player.playOnceWithSound(playAndRecord: false, seek: seek)
            XCTAssertEqual(source.seeks.map(\.id), [0, 1]); XCTAssertEqual(source.seeks.last?.position, 0)
            player.playOnceWithSound(playAndRecord: false, seek: seek)
            XCTAssertEqual(source.seeks.map(\.id), [0, 1]); player.pause()
        }
        let source = StubPlayerSource(), player = makePlayer(source, sound: true, muted: true)
        player.pause(); player.setSoundMuted(soundMuted: false); player.playOnceWithSound(playAndRecord: false, seek: .none)
        XCTAssertEqual(source.seeks.map(\.id), [0])
        player.continuePlayingWithoutSound(seek: .none); player.playOnceWithSound(playAndRecord: false, seek: .timecode(7))
        XCTAssertEqual(source.seeks.map(\.id), [0, 1]); XCTAssertEqual(source.seeks.last?.position, 7); player.pause()
    }
}
