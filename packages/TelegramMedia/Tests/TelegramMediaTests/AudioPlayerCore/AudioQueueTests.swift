import AccountTestSupport
import MediaPlayerCore
import PlatformServices
import SwiftSignalKit
import TelegramCore
@testable import TelegramMedia
import XCTest

final class AudioQueueTests: XCTestCase {
    func testASongTicksOnlyWhileAWindowCanBeSeen() {
        let exposed = ValuePromise<Bool>(true, ignoreRepeated: true)
        var count = 0
        let ticking = APController.ticks(while: exposed.get()).start(next: { count += 1 })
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
}
