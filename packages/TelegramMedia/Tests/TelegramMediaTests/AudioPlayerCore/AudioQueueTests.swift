import AccountTestSupport
import MediaPlayerCore
import PlatformServices
import SwiftSignalKit
import TelegramCore
@testable import TelegramMedia
import XCTest

func makePlaybackQueue(_ count: Int, kind: APPlayback.Kind = .music, preferred: Int = 0, session: UUID = UUID()) -> APPlayback {
    var queue = APPlayback(kind: kind, rate: 1, volume: 1)
    _ = queue.reduce(.start, from: nil, request: UUID(), choice: 0)
    _ = queue.reduce(.order(kind == .music ? .random : .normal), from: nil, request: UUID(), choice: 0)
    let tracks = (0 ..< count).map { APPlayback.Track(id: .id(AnyHashable($0)), resource: EngineMediaResource.Id("\($0)")) }
    _ = queue.reduce(.playlist(tracks, preferred: preferred, updated: false), from: queue.subscription, request: session, choice: 0)
    return queue
}

final class AudioQueueTests: XCTestCase {
    private func play(_ event: APPlayback.Event, in queue: inout APPlayback) -> Int? {
        for effect in queue.reduce(event, from: nil, request: UUID(), choice: 0) ?? [] {
            if case let .advance(index) = effect { _ = queue.reduce(.select(index), from: nil, request: UUID(), choice: 0) }
            if case .finish = effect { return nil }
        }
        return queue.current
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
        var queue = makePlaybackQueue(1)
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
        var interpolations: [TimeInterval?] = []
        let updates = item.stateValue.start(next: { interpolations.append($0.interpolatedTime) })
        defer { updates.dispose() }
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
        item.tick()
        XCTAssertEqual(state(.paused, since: now - 5), .paused(current: 10, duration: 100, progress: 0.1))
        XCTAssertEqual(interpolations, [nil, nil, nil, 10, nil])
    }

    func testShufflePreviousSkipsTheReselectedSong() {
        var queue = makePlaybackQueue(2)
        for i in 0 ..< 100 {
            let actions: [APPlayback.Event] = [.step(forward: true), .select(i % 2), .step(forward: false)]
            XCTAssertEqual(actions.map { play($0, in: &queue) }, [1 - i % 2, i % 2, 1 - i % 2])
        }
    }

    func testShuffleEndsAfterEverySongWasPlayedOnce() {
        var queue = makePlaybackQueue(4)
        XCTAssertEqual([queue.current] + (0 ..< 4).map { _ in play(.ended, in: &queue) }, [0, 1, 2, 3, nil])
    }

    func testReplayingASongDoesNotEndTheShuffleEarly() {
        for replays in 1 ... 3 {
            var queue = makePlaybackQueue(4)
            for _ in 0 ..< replays {
                XCTAssertEqual(play(.ended, in: &queue), 1)
                XCTAssertEqual(play(.select(0), in: &queue), 0)
            }
            XCTAssertEqual((0 ..< 4).map { _ in play(.ended, in: &queue) }, [1, 2, 3, nil])
        }
    }
}
