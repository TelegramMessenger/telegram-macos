import AccountTestSupport
import MediaPlayerCore
import PlatformServices
import SwiftSignalKit
import TelegramCore
@testable import TelegramMedia
import XCTest

final class AudioQueueTests: XCTestCase {
    private func shuffled(_ count: Int) -> APPlayback {
        var queue = APPlayback(kind: .music, rate: 1, volume: 1)
        let subscription = UUID()
        _ = queue.reduce(.start, from: nil, request: subscription, choice: 0)
        _ = queue.reduce(.order(.random), from: nil, request: UUID(), choice: 0)
        let tracks = (0 ..< count).map { APPlayback.Track(id: .id(AnyHashable($0)), resource: EngineMediaResource.Id("\($0)")) }
        _ = queue.reduce(.playlist(tracks, preferred: 0, updated: false), from: subscription, request: UUID(), choice: 0)
        return queue
    }
    private func finishSong(_ queue: inout APPlayback) -> Bool {
        for effect in queue.reduce(.ended, from: nil, request: UUID(), choice: 0) ?? [] {
            if case let .advance(index) = effect { _ = queue.reduce(.select(index), from: nil, request: UUID(), choice: 0) }
            if case .finish = effect { return true }
        }
        return false
    }

    func testASongTicksOnlyWhileAWindowCanBeSeen() {
        let exposed = ValuePromise<Bool>(true, ignoreRepeated: true)
        var count = 0
        let ticking = APPlayerAdapter.ticks(while: exposed.get()).start(next: { count += 1 })
        defer { ticking.dispose() }
        RunLoop.main.run(until: Date() + 0.7)
        XCTAssertGreaterThan(count, 2)
        exposed.set(false)
        count = 0
        RunLoop.main.run(until: Date() + 0.7)
        XCTAssertEqual(count, 0)
        exposed.set(true)
        XCTAssertEqual(count, 1)
    }

    func testAStatusThatTellsNothingNewChangesNothing() {
        var queue = shuffled(1)
        func effects(at time: Double, _ position: Double, rate: Double = 1) -> Int? {
            queue.reduce(.status(MediaPlayerStatus(generationTimestamp: time, duration: 100, dimensions: .zero, timestamp: position, baseRate: rate, volume: 1, seekId: 0, status: .playing)), from: nil, request: UUID(), choice: 0)?.count
        }
        XCTAssertEqual([effects(at: 50, 10), effects(at: 53, 13.02), effects(at: 56, 20), effects(at: 57, 21, rate: 2)], [2, 0, 2, 2])
        XCTAssertEqual(queue.reduce(.fetching(0.5), from: nil, request: UUID(), choice: 0)?.count, 0)
    }

    func testAPlayingSongKnowsItsPositionWithoutATick() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let account = try OfflineAccount.open(at: root.path).account
        let item = APItem(.single(APSingleWrapper(resource: LocalFileMediaResource(fileId: 1), name: nil, performer: nil, duration: 100, id: 1)), account)
        func state(_ status: MediaPlayerPlaybackStatus, since: Double) -> APState {
            item.status = MediaPlayerStatus(generationTimestamp: since, duration: 100, dimensions: .zero, timestamp: 10, baseRate: 2, volume: 1, seekId: 0, status: status)
            item.state = item.status.audioState
            return item.state
        }
        let now = PlatformClock.now
        guard case let .playing(current, _, _) = state(.playing, since: now - 5) else { return XCTFail() }
        XCTAssertEqual(current, 20, accuracy: 1)
        XCTAssertEqual(state(.playing, since: now - 500), .playing(current: 100, duration: 100, progress: 1))
        XCTAssertEqual(state(.playing, since: 0), .playing(current: 10, duration: 100, progress: 0.1))
        XCTAssertEqual(state(.paused, since: now - 5), .paused(current: 10, duration: 100, progress: 0.1))
    }

    func testShufflePreviousSkipsTheReselectedSong() {
        var queue = shuffled(2)
        for i in 0 ..< 100 {
            let actions: [APPlayback.Event] = [.step(forward: true), .select(i % 2), .step(forward: false)]
            let songs = actions.map { action -> Int? in _ = queue.reduce(action, from: nil, request: UUID(), choice: 0); return queue.current }
            XCTAssertEqual(songs, [1 - i % 2, i % 2, 1 - i % 2])
        }
    }
    func testShuffleEndsAfterEverySongWasPlayedOnce() { checkShuffle(replays: 0) }
    func testReplayingASongDoesNotEndTheShuffleEarly() { (1 ... 3).forEach(checkShuffle) }
    private func checkShuffle(replays: Int) {
        var queue = shuffled(4), heard: [Int?] = [queue.current]
        for _ in 0 ..< replays {
            XCTAssertFalse(finishSong(&queue))
            _ = queue.reduce(.select(0), from: nil, request: UUID(), choice: 0)
        }
        while heard.count < 10 && !finishSong(&queue) { heard.append(queue.current) }
        if replays == 0 { XCTAssertEqual(heard, [0, 1, 2, 3]) }
        XCTAssertEqual(Set(heard), [0, 1, 2, 3])
    }
}
