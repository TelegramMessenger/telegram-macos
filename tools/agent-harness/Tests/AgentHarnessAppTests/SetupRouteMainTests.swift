import XCTest
@testable import AgentHarnessApp

final class SetupRouteMainTests: XCTestCase {
    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0

        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func add() {
            lock.lock()
            value += 1
            lock.unlock()
        }
    }

    func testABlockThatTimedOutBeforeItStartedNeverRunsLater() {
        let counter = Counter()
        let answered = expectation(description: "answered")
        var result: Int? = 7
        DispatchQueue.global().async {
            result = HarnessController.onMain(timeout: 0.1) { () -> Int in
                counter.add()
                return 1
            }
            answered.fulfill()
        }
        usleep(400_000)
        wait(for: [answered], timeout: 2)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertNil(result, "the caller got a busy answer")
        XCTAssertEqual(counter.count, 0, "and the action never ran behind its back")
    }

    func testABlockThatStartedIsAwaitedEvenPastTheTimeout() {
        let counter = Counter()
        let answered = expectation(description: "answered")
        var result: Int?
        DispatchQueue.global().async {
            result = HarnessController.onMain(timeout: 0.05) { () -> Int in
                usleep(200_000)
                counter.add()
                return 2
            }
            answered.fulfill()
        }
        wait(for: [answered], timeout: 2)
        XCTAssertEqual(result, 2, "the answer matches what happened")
        XCTAssertEqual(counter.count, 1)
    }
}
