import SwiftSignalKit
import XCTest
@testable import StoriesUI

final class StoryMediaActionsTests: XCTestCase {
    func testStoryMutationRejectsReentryAndAllowsRetryAfterCancellation() {
        let mutation = StoryMutation()
        var starts = 0
        var completions = 0
        func request(_ signal: Signal<Never, NoError>) {
            mutation.run(signal, progress: { signal in
                starts += 1
                return signal
            }, failed: { XCTFail("Unexpected failure") }) { id in
                XCTAssertTrue(mutation.isCurrent(id))
                completions += 1
                request(.complete())
            }
        }
        request(.never())
        request(.complete())
        mutation.suspend { request(.complete()) }
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(completions, 0)
        mutation.resume()
        request(.complete())
        XCTAssertEqual(starts, 2)
        XCTAssertEqual(completions, 1)
        XCTAssertTrue(mutation.canStart)
        mutation.dispose()
    }

    func testValueRequestsPublishBeforeCompletionAndRespectCancellation() {
        let mutation = StoryMutation()
        let pending = Promise<Int>()
        var results: [String] = []
        func run(_ signal: Signal<Int, NoError>) {
            mutation.runRequest(signal, progress: { $0 }, next: { value in
                results.append("value \(value)")
                run(.single(99))
            }, failed: { XCTFail("Unexpected failure") }, completed: { _ in results.append("complete") })
        }
        run(pending.get())
        mutation.suspend()
        pending.set(.single(10))
        XCTAssertEqual(results, [])
        mutation.resume()
        run(.single(20))
        XCTAssertEqual(results, ["value 20", "complete"])
    }
}
