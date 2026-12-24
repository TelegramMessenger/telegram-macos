import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramContext

final class OnlineMemberLifetimeTests: XCTestCase {
    func testNestedCountReplacesAnOlderDeliveryForRemainingReaders() {
        Queue.mainQueue().sync {
            let owner = PeerChannelMembersOnlineContexts()
            let values = ValuePipe<Int32>()
            let first = owner.subscribe(peerId: PeerId(1), request: values.signal()) { count in
                if count == 1 { values.putNext(2) }
            }
            var received: [Int32] = []
            let second = owner.subscribe(peerId: PeerId(1), request: .never()) { received.append($0) }
            values.putNext(1)
            XCTAssertEqual(received, [0, 2])
            let late = owner.subscribe(peerId: PeerId(1), request: .never()) { XCTAssertEqual($0, 2) }
            late.dispose()
            values.putNext(2)
            XCTAssertEqual(received, [0, 2, 2])
            first.dispose()
            second.dispose()
        }
    }

    func testNewerInlineCountSupersedesQueuedCountWithoutDroppingSubsequentReplies() {
        let drained = expectation(description: "Queued counts drained")
        let owner = PeerChannelMembersOnlineContexts()
        let values = ValuePipe<Int32>()
        var token: Disposable?
        var seen: [Int32] = []
        Queue.mainQueue().sync {
            token = owner.subscribe(peerId: PeerId(1), request: values.signal()) { seen.append($0) }
            let sent = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                values.putNext(1)
                sent.signal()
            }
            XCTAssertEqual(sent.wait(timeout: .now() + 2), .success)
            values.putNext(2)
            XCTAssertEqual(seen, [0, 2])
            DispatchQueue.global().async {
                values.putNext(3)
                values.putNext(4)
                DispatchQueue.main.async { drained.fulfill() }
            }
        }
        wait(for: [drained], timeout: 2)
        Queue.mainQueue().sync {
            let late = owner.subscribe(peerId: PeerId(1), request: .never()) { seen.append($0) }
            XCTAssertEqual(seen, [0, 2, 3, 4, 4])
            late.dispose()
            token?.dispose()
        }
    }

    func testReaderDisposedDuringCountDeliveryIsSkipped() {
        Queue.mainQueue().sync {
            let owner = PeerChannelMembersOnlineContexts()
            let values = ValuePipe<Int32>()
            var second: Disposable?
            let first = owner.subscribe(peerId: PeerId(1), request: values.signal()) { _ in second?.dispose() }
            var received: [Int32] = []
            second = owner.subscribe(peerId: PeerId(1), request: .never()) { received.append($0) }
            values.putNext(1)
            values.putNext(2)
            XCTAssertEqual(received, [0])
            first.dispose()
        }
    }

    func testReaderStorageAndReleaseWithAnActivePoll() {
        final class Reader {
            var count: Int32 = 0
        }
        Queue.mainQueue().sync {
            let owner = PeerChannelMembersOnlineContexts()
            let first = owner.subscribe(peerId: PeerId(1), request: .never()) { _ in }
            let count = 256
            func measureReaders() -> Int {
                weak var last: Reader?
                var subscriptions: [Disposable] = []
                subscriptions.reserveCapacity(count)
                #if os(macOS)
                var before = malloc_statistics_t()
                var after = malloc_statistics_t()
                malloc_zone_statistics(nil, &before)
                #endif
                for _ in 0..<count {
                    let reader = Reader()
                    last = reader
                    subscriptions.append(owner.subscribe(peerId: PeerId(1), request: .never()) { reader.count = $0 })
                }
                #if os(macOS)
                malloc_zone_statistics(nil, &after)
                #endif
                XCTAssertNotNil(last)
                for subscription in subscriptions { subscription.dispose() }
                XCTAssertNil(last)
                #if os(macOS)
                return Int(after.blocks_in_use) - Int(before.blocks_in_use)
                #else
                return 0
                #endif
            }
            _ = measureReaders()
            let samples = (0..<5).map { _ in measureReaders() }.sorted()
            #if os(macOS)
            XCTAssertLessThan(samples[2], count * 6)
            #endif
            first.dispose()
        }
    }

    func testWorkerReplyWaitsForMainAndSkipsClosedReaders() {
        let delivered = expectation(description: "Count delivered on main")
        let owner = PeerChannelMembersOnlineContexts()
        let values = ValuePipe<Int32>()
        var live: Disposable?
        var received: [Int32] = []
        Queue.mainQueue().sync {
            let closed = owner.subscribe(peerId: PeerId(1), request: values.signal(), updated: {
                XCTAssertEqual($0, 0)
            })
            live = owner.subscribe(peerId: PeerId(1), request: .never(), updated: { count in
                XCTAssertTrue(Thread.isMainThread)
                received.append(count)
                if count == 42 { delivered.fulfill() }
            })
            let sent = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                values.putNext(42)
                sent.signal()
            }
            XCTAssertEqual(sent.wait(timeout: .now() + 2), .success)
            closed.dispose()
            XCTAssertEqual(received, [0])
        }
        wait(for: [delivered], timeout: 2)
        withExtendedLifetime(owner) {
            Queue.mainQueue().sync {
                XCTAssertEqual(received, [0, 42])
                var replay: [Int32] = []
                let late = owner.subscribe(peerId: PeerId(1), request: .never(), updated: { replay.append($0) })
                XCTAssertEqual(replay, [42])
                late.dispose()
                live?.dispose()
            }
        }
    }

    func testReleasingOwnerStopsAnActiveRequest() {
        Queue.mainQueue().sync {
            var cancellations = 0
            let request = Signal<Int32, NoError> { _ in
                return ActionDisposable { cancellations += 1 }
            }
            var owner: PeerChannelMembersOnlineContexts? = PeerChannelMembersOnlineContexts()
            let subscription = owner!.subscribe(peerId: PeerId(1), request: request, updated: { _ in })
            XCTAssertEqual(cancellations, 0)
            owner = nil
            XCTAssertEqual(cancellations, 1)
            subscription.dispose()
            XCTAssertEqual(cancellations, 1)
        }
    }

    func testReturningDuringGracePeriodReusesThePollWithoutRetainingItsOwner() {
        Queue.mainQueue().sync {
            var starts = 0
            var cancellations = 0
            let request = Signal<Int32, NoError> { subscriber in
                starts += 1
                subscriber.putNext(42)
                return ActionDisposable { cancellations += 1 }
            }
            weak var retained: PeerChannelMembersOnlineContexts?
            var values: [Int32] = []
            autoreleasepool {
                let owner = PeerChannelMembersOnlineContexts()
                retained = owner
                for _ in 0..<3 {
                    let subscription = owner.subscribe(peerId: PeerId(2), request: request, updated: { values.append($0) })
                    subscription.dispose()
                    XCTAssertEqual(cancellations, 0)
                }
                XCTAssertEqual(starts, 1)
                XCTAssertEqual(values, [42, 42, 42])
            }
            XCTAssertNil(retained)
            XCTAssertEqual(cancellations, 1)
        }
    }
}
