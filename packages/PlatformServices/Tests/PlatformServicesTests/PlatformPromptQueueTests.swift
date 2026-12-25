import Foundation
import PlatformServices
import XCTest

final class PlatformPromptQueueTests: XCTestCase {
    func testAPromptStartsOnceTheOneBeforeItHasEndedOrIsLetGo() {
        var queue: PlatformPromptQueue? = PlatformPromptQueue()
        var started: [Int] = [], turns: [PlatformObservation] = []
        for id in 0 ..< 4 {
            queue?.add {
                started.append(id)
                turns.append($0)
            }
        }
        XCTAssertEqual(started, [0])
        (0 ..< 2).forEach { _ in turns[0].cancel() }
        XCTAssertEqual(started, [0, 1])
        withExtendedLifetime(turns.removeLast()) { XCTAssertEqual(started, [0, 1]) }
        XCTAssertEqual(started, [0, 1, 2])
        queue = nil
        turns[1].cancel()
        XCTAssertEqual(started, [0, 1, 2, 3])
    }

    func testAPromptAddedWhileAnotherEndsStartsOnce() {
        let queue = PlatformPromptQueue(), lock = NSLock()
        var starts = 0
        for round in 1 ... 20_000 {
            var first: PlatformObservation?
            queue.add { first = $0 }
            DispatchQueue.concurrentPerform(iterations: 2) { [first] in
                guard $0 == 0 else { first?.cancel(); return }
                queue.add {
                    lock.withLock { starts += 1 }
                    $0.cancel()
                }
            }
            guard lock.withLock({ starts }) == round else { return XCTFail("\(starts) of \(round)") }
        }
    }
}
