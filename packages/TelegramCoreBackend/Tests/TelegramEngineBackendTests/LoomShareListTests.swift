import Foundation
import SwiftSignalKit
import XCTest
@testable import TelegramEngineBackend

final class LoomShareListTests: XCTestCase {
    func testAValueQueuedForTheMainThreadSurvivesTheEndOfItsSignal() {
        let queued = DispatchSemaphore(value: 0)
        let signal = Signal<Int, NoError> { subscriber in
            DispatchQueue.global().async {
                subscriber.putNext(1)
                queued.signal()
            }
            queued.wait()
            subscriber.putCompletion()
            return EmptyDisposable
        }
        var values: [Int] = []
        let ended = expectation(description: "ended")
        _ = (signal |> onMainQueue(until: { _ in true })).start(next: { values.append($0) }, completed: { ended.fulfill() })
        waitForExpectations(timeout: 5)
        XCTAssertEqual(values, [1])
    }

    func testAListThatIsStillLoadingIsFollowedUntilItIsThere() {
        let source = ValuePipe<Int>()
        var values: [Int] = []
        let ended = expectation(description: "ended")
        _ = (source.signal() |> onMainQueue(until: { $0 > 1 })).start(next: { values.append($0) }, completed: { ended.fulfill() })
        for value in 0 ..< 5 { source.putNext(value) }
        waitForExpectations(timeout: 5)
        XCTAssertEqual(values, [0, 1, 2])
    }
}
