import XCTest
import SwiftSignalKit
import TelegramCore
@testable import ChatMessageRules

final class ThrottledProcessingManagerTests: XCTestCase {
    private final class ManualClock {
        private struct Entry { let id: Int; let fireTime: Double; let fire: () -> Void; var cancelled = false }
        private let lock = NSLock()
        let workerQueue = Queue(name: "ThrottledProcessingManagerTests")
        private var currentTime = 1000.0, nextId = 0, entries: [Entry] = []

        func now() -> Double { lock.lock(); defer { lock.unlock() }; return currentTime }

        func schedule(_ timeout: Double, on _: Queue, completion: @escaping () -> Void) -> Disposable {
            lock.lock(); let id = nextId; nextId += 1
            entries.append(Entry(id: id, fireTime: currentTime + timeout, fire: completion)); lock.unlock()
            return ActionDisposable { [weak self] in
                guard let self else { return }
                self.lock.lock()
                if let i = self.entries.firstIndex(where: { $0.id == id }) { self.entries[i].cancelled = true }
                self.lock.unlock()
            }
        }

        func advance(by seconds: Double) {
            workerQueue.sync {}
            lock.lock(); let target = currentTime + seconds; lock.unlock()
            while true {
                lock.lock()
                entries.removeAll(where: \.cancelled)
                guard let next = entries.indices.min(by: { entries[$0].fireTime != entries[$1].fireTime ? entries[$0].fireTime < entries[$1].fireTime : entries[$0].id < entries[$1].id }),
                      entries[next].fireTime <= target + 1e-9 else {
                    currentTime = target; lock.unlock(); workerQueue.sync {}; return
                }
                let entry = entries.remove(at: next); currentTime = entry.fireTime; lock.unlock()
                workerQueue.sync { entry.fire() }
            }
        }
    }

    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(1))
    private func ids(_ values: [Int32]) -> [EngineMessage.Id] { values.map { EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0) } }

    private func makeManager(_ batches: Atomic<[Set<EngineMessage.Id>]>, clock: ManualClock, interval: Double? = 0.1) -> ChatMessageThrottledProcessingManager {
        let m = ChatMessageThrottledProcessingManager(delay: 0.05, submitInterval: interval, queue: clock.workerQueue, now: { clock.now() }, schedule: { clock.schedule($0, on: $1, completion: $2) }, deliver: { $0() })
        m.process = { ids in _ = batches.modify { $0 + [ids] } }
        return m
    }

    func testRepollingActiveToggleAndSingleSubmitMode() {
        let c1 = ManualClock(), b1 = Atomic<[Set<EngineMessage.Id>]>(value: [])
        let m1 = makeManager(b1, clock: c1)
        m1.add(ids([1, 2])); c1.advance(by: 0.1); m1.add(ids([3])); c1.advance(by: 0.1)
        _ = b1.swap([]); c1.advance(by: 0.6)
        let repolled = b1.with { $0 }
        XCTAssertTrue(repolled.count >= 2 && repolled.allSatisfy { $0 == Set(ids([3])) })
        m1.add([]); c1.advance(by: 0.2); _ = b1.swap([]); c1.advance(by: 0.6)
        XCTAssertTrue(b1.with { $0 }.isEmpty)

        let c2 = ManualClock(), b2 = Atomic<[Set<EngineMessage.Id>]>(value: [])
        let m2 = makeManager(b2, clock: c2)
        m2.add(ids([1, 2])); c2.advance(by: 0.3); XCTAssertFalse(b2.with { $0 }.isEmpty)
        m2.setActive(false); c2.advance(by: 0.2); _ = b2.swap([]); c2.advance(by: 0.6)
        XCTAssertTrue(b2.with { $0 }.isEmpty)
        m2.setActive(true); c2.advance(by: 0.3)
        XCTAssertEqual(b2.with { $0 }.first, Set(ids([1, 2])))

        let c3 = ManualClock(), b3 = Atomic<[Set<EngineMessage.Id>]>(value: [])
        let m3 = makeManager(b3, clock: c3, interval: nil)
        m3.add(ids([1, 2])); m3.add(ids([1, 2])); c3.advance(by: 0.5)
        XCTAssertEqual(b3.with { $0 }, [Set(ids([1, 2]))])
    }
}
