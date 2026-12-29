import Foundation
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

    func testShuffleEndsAfterEverySongWasPlayedOnce() {
        var queue = shuffled(4), heard: [Int?] = [queue.current]
        while !finishSong(&queue), heard.count < 10 { heard.append(queue.current) }
        XCTAssertEqual(heard, [0, 1, 2, 3])
    }

    func testReplayingASongDoesNotEndTheShuffleEarly() {
        for replays in 1 ... 3 {
            var queue = shuffled(4)
            XCTAssertFalse(finishSong(&queue))
            for _ in 0 ..< replays {
                _ = queue.reduce(.select(0), from: nil, request: UUID(), choice: 0)
                XCTAssertFalse(finishSong(&queue))
            }
            var heard: Set<Int?> = [0, queue.current]
            for _ in 0 ..< 10 where !finishSong(&queue) { heard.insert(queue.current) }
            XCTAssertEqual(heard, [0, 1, 2, 3])
        }
    }
}
