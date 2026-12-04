import XCTest
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import ChatUI

final class ThrottledProcessingManagerTests: XCTestCase {
    private final class ManualClock {
        private struct Entry {
            let id: Int
            let fireTime: Double
            let fire: () -> Void
            var cancelled = false
        }

        private let lock = NSLock()
        private let queue = Queue(name: "ThrottledProcessingManagerTests")
        private var currentTime: Double = 1000.0
        private var nextId = 0
        private var entries: [Entry] = []

        var workerQueue: Queue { queue }

        func now() -> Double {
            lock.lock()
            defer { lock.unlock() }
            return currentTime
        }

        func schedule(_ timeout: Double, on _: Queue, completion: @escaping () -> Void) -> Disposable {
            lock.lock()
            let id = nextId
            nextId += 1
            entries.append(Entry(id: id, fireTime: currentTime + timeout, fire: completion))
            lock.unlock()
            return ActionDisposable { [weak self] in
                guard let self else { return }
                self.lock.lock()
                if let index = self.entries.firstIndex(where: { $0.id == id }) {
                    self.entries[index].cancelled = true
                }
                self.lock.unlock()
            }
        }

        func advance(by seconds: Double) {
            queue.sync {}
            lock.lock()
            let target = currentTime + seconds
            lock.unlock()
            while true {
                lock.lock()
                entries.removeAll(where: { $0.cancelled })
                guard let nextIndex = entries.indices.min(by: { lhs, rhs in
                    if entries[lhs].fireTime != entries[rhs].fireTime {
                        return entries[lhs].fireTime < entries[rhs].fireTime
                    }
                    return entries[lhs].id < entries[rhs].id
                }), entries[nextIndex].fireTime <= target + 1e-9 else {
                    currentTime = target
                    lock.unlock()
                    queue.sync {}
                    return
                }
                let entry = entries.remove(at: nextIndex)
                currentTime = entry.fireTime
                lock.unlock()
                queue.sync {
                    entry.fire()
                }
            }
        }
    }

    private let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(1))

    private func ids(_ values: [Int32]) -> [MessageId] {
        return values.map { MessageId(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: $0) }
    }

    private func makeManager(_ batches: Atomic<[Set<MessageId>]>, clock: ManualClock, submitInterval: Double? = 0.1) -> ChatMessageThrottledProcessingManager {
        let manager = ChatMessageThrottledProcessingManager(
            delay: 0.05,
            submitInterval: submitInterval,
            queue: clock.workerQueue,
            now: { clock.now() },
            schedule: { timeout, queue, completion in clock.schedule(timeout, on: queue, completion: completion) },
            deliver: { $0() }
        )
        manager.process = { ids in
            let _ = batches.modify { $0 + [ids] }
        }
        return manager
    }

    func testRepollsOnlyTheLatestVisibleBatch() {
        let clock = ManualClock()
        let batches = Atomic<[Set<MessageId>]>(value: [])
        let manager = self.makeManager(batches, clock: clock)

        manager.add(self.ids([1, 2]))
        clock.advance(by: 0.1)
        manager.add(self.ids([3]))
        clock.advance(by: 0.1)
        let _ = batches.swap([])
        clock.advance(by: 0.6)

        let repolled = batches.with { $0 }
        XCTAssertGreaterThanOrEqual(repolled.count, 2)
        for batch in repolled {
            XCTAssertEqual(batch, Set(self.ids([3])))
        }
    }

    func testInactiveManagerStopsPolling() {
        let clock = ManualClock()
        let batches = Atomic<[Set<MessageId>]>(value: [])
        let manager = self.makeManager(batches, clock: clock)

        manager.add(self.ids([1, 2]))
        clock.advance(by: 0.3)
        XCTAssertFalse(batches.with { $0 }.isEmpty)

        manager.setActive(false)
        clock.advance(by: 0.2)
        let _ = batches.swap([])
        clock.advance(by: 0.6)
        XCTAssertTrue(batches.with { $0 }.isEmpty)

        manager.setActive(true)
        clock.advance(by: 0.3)
        let resumed = batches.with { $0 }
        XCTAssertFalse(resumed.isEmpty)
        XCTAssertEqual(resumed.first, Set(self.ids([1, 2])))
    }

    func testManagerWithoutSubmitIntervalProcessesOnce() {
        let clock = ManualClock()
        let batches = Atomic<[Set<MessageId>]>(value: [])
        let manager = self.makeManager(batches, clock: clock, submitInterval: nil)
        manager.add(self.ids([1, 2]))
        manager.add(self.ids([1, 2]))
        clock.advance(by: 0.5)
        XCTAssertEqual(batches.with { $0 }, [Set(self.ids([1, 2]))])
    }
}
