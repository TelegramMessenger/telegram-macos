import Foundation
import Postbox
import XCTest
@testable import ClientMediaCore

final class AudioQueueTests: XCTestCase {
    private final class Output: AudioQueueOutput {
        final class Player {}

        var log: [String] = []
        var session = UUID()
        var player: Player?
        var changes = 0

        func open(_ track: AudioQueue.Track, session: UUID) {
            self.session = session
            player = Player()
            log.append("open \(track.id)")
        }
        func close() {
            if player != nil { log.append("close") }
            player = nil
        }
        func resume() { log.append("resume") }
        func pause() { log.append("pause") }
        func seek(_ seconds: Double) { log.append("seek \(seconds)") }
        func adjust(rate: Double, volume: Float) { log.append("rate \(rate) volume \(volume)") }
        func consume(_ track: AudioQueue.Track) { log.append("consume \(track.id)") }
        func changed() { changes += 1 }
        func finished() { log.append("finished") }
    }

    private let output = Output()

    private func track(_ id: Int) -> AudioQueue.Track { AudioQueue.Track(id: id, resource: MediaResourceId("track \(id)")) }

    private func queue(_ start: Int, of ids: [Int] = [5, 4, 3, 2, 1], isVoice: Bool = false) -> AudioQueue {
        let queue = AudioQueue(track(start), isVoice: isVoice, rate: 1, volume: 1, output: output)
        queue.start()
        queue.replace(ids.map(track))
        return queue
    }

    private func current(_ queue: AudioQueue) -> Int? { queue.track?.id as? Int }

    func testTheTappedTrackKeepsPlayingWhenItsNeighborsArrive() {
        let queue = AudioQueue(track(3), isVoice: false, rate: 1, volume: 1, output: output)
        queue.start()
        queue.replace([track(2), track(1)])
        XCTAssertEqual(queue.tracks, [track(3)])
        queue.replace([5, 4, 3, 2, 1].map(track))
        XCTAssertEqual(queue.tracks.count, 5)
        XCTAssertEqual(output.log, ["open 3"])
        XCTAssertEqual(current(queue), 3)
        XCTAssertEqual(queue.state.status, .playing)
    }

    func testDeletingTheCurrentTrackMovesOnOrEnds() {
        let queue = queue(3)
        queue.replace([5, 4, 2, 1].map(track))
        XCTAssertEqual(output.log, ["open 3", "close", "open 4"])
        queue.pause()
        queue.replace([5, 2, 1].map(track))
        XCTAssertEqual(output.log.suffix(3), ["pause", "close", "finished"])
        XCTAssertNil(output.player)
    }

    func testVoiceMessagesPlayFromOldToNewAndStopAtTheNewest() {
        let queue = queue(3, isVoice: true)
        output.log = []
        queue.ended(session: output.session)
        queue.ended(session: output.session)
        XCTAssertEqual(output.log, ["close", "open 4", "consume 4", "close", "open 5", "consume 5"])
        XCTAssertFalse(queue.hasNext)
        XCTAssertFalse(queue.step(forward: true))
        queue.ended(session: output.session)
        XCTAssertEqual(output.log.suffix(2), ["close", "finished"])
        XCTAssertNil(output.player)
    }

    func testMusicGoesAroundTheListAndFollowsTheRepeatMode() {
        let queue = queue(4)
        queue.step(forward: true)
        XCTAssertEqual(current(queue), 5)
        queue.step(forward: true)
        XCTAssertEqual(current(queue), 1)
        queue.step(forward: false)
        XCTAssertEqual(current(queue), 5)
        queue.cycleRepeat()
        XCTAssertEqual(queue.state.repeatState, .circle)
        queue.select(5)
        queue.ended(session: output.session)
        XCTAssertEqual(current(queue), 1)
        queue.cycleRepeat()
        queue.ended(session: output.session)
        XCTAssertEqual(queue.state.repeatState, .one)
        XCTAssertEqual(current(queue), 1)
    }

    func testSeekStaysInsideTheTrack() {
        let queue = queue(3)
        XCTAssertFalse(queue.seek(4))
        queue.report(position: 1, duration: 10, isPlaying: true, session: output.session)
        output.log = []
        for target in [-3.0, 4, 99] { XCTAssertTrue(queue.seek(target)) }
        XCTAssertFalse(queue.seek(.nan))
        XCTAssertFalse(queue.seek(.infinity))
        XCTAssertEqual(output.log, ["seek 0.0", "seek 4.0", "seek 10.0"])
    }

    func testPauseResumeRateAndVolumeReachThePlayer() {
        let queue = queue(3)
        output.log = []
        queue.toggle()
        XCTAssertEqual(queue.state.status, .paused)
        queue.toggle()
        queue.rate(1.5)
        queue.rate(1.5)
        queue.volume(0)
        XCTAssertEqual(output.log, ["pause", "resume", "rate 1.5 volume 1.0", "rate 1.5 volume 0.0"])
        XCTAssertEqual(queue.state.status, .playing)
    }

    func testAFinishedPlayerCannotMoveTheQueue() {
        let queue = queue(3), old = output.session
        queue.step(forward: true)
        output.log = []
        queue.ended(session: old)
        queue.report(position: 9, duration: 9, isPlaying: true, session: old)
        XCTAssertEqual(output.log, [])
        XCTAssertEqual(current(queue), 4)
    }

    func testClosingReleasesThePlayerAndIgnoresLateLists() {
        let queue = queue(3)
        weak var player = output.player
        XCTAssertNotNil(player)
        queue.close()
        XCTAssertNil(player)
        XCTAssertEqual(output.log, ["open 3", "close", "finished"])
        queue.replace([track(3)])
        queue.ended(session: output.session)
        XCTAssertEqual(output.log, ["open 3", "close", "finished"])
        XCTAssertEqual(queue.state.status, .stopped)
    }

    func testTheOutputDoesNotKeepTheQueueAlive() {
        weak var known: AudioQueue?
        autoreleased {
            let queue = queue(2)
            known = queue
            queue.close()
        }
        XCTAssertNil(known)
    }

    private func autoreleased(_ body: () -> Void) { body() }
}
