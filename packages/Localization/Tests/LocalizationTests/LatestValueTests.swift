import SwiftSignalKit
import XCTest
@testable import Localization

final class LatestValueTests: XCTestCase {
    private func inBackground(_ work: @escaping () -> Void) {
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { work(); done.signal() }
        done.wait()
    }

    func testAReaderWaitsForTheFirstValueAndGetsItBeforePublishReturnsOnMain() {
        let latest = LatestValue<Int>()
        var received: [Int] = []
        let reader = latest.subscribe(Subscriber(next: { received.append($0) }, error: nil, completed: nil))
        XCTAssertEqual(received, [])
        latest.publish { _ in 1 }
        XCTAssertEqual(received, [1])
        latest.publish { _ in nil }
        XCTAssertEqual(received, [1])
        reader.dispose()
        latest.publish { _ in 2 }
        XCTAssertEqual(received, [1])
    }

    func testValuesFromTheBackgroundArriveOnMainAndAnOlderOneNeverFollowsANewerOne() {
        let latest = LatestValue(0)
        var received: [Int] = []
        let reader = latest.subscribe(Subscriber(next: { XCTAssertTrue(Thread.isMainThread); received.append($0) }, error: nil, completed: nil))
        inBackground { latest.publish { ($0 ?? 0) + 1 } }
        XCTAssertEqual(received, [0])
        latest.publish { ($0 ?? 0) + 1 }
        XCTAssertEqual(received, [0, 2])
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        XCTAssertEqual(received, [0, 2])
        reader.dispose()
    }

    func testAValuePublishedByAReaderReplacesTheOneStillBeingDelivered() {
        let latest = LatestValue<Int>()
        var received: [Int] = []
        let readers = (0 ..< 2).map { _ in
            latest.subscribe(Subscriber(next: { value in
                received.append(value)
                if value == 1 { latest.publish { _ in 2 } }
            }, error: nil, completed: nil))
        }
        latest.publish { _ in 1 }
        XCTAssertEqual(received, [1, 2, 2])
        readers.forEach { $0.dispose() }
    }

    func testAReaderThatWasNeverDisposedDoesNotKeepTheValueAlive() {
        var latest: LatestValue<Int>? = LatestValue(0)
        weak var released = latest
        var reader = latest?.subscribe(Subscriber(next: { _ in }, error: nil, completed: nil))
        latest = nil
        XCTAssertNil(released)
        reader = nil
        XCTAssertNil(reader)
    }
}
