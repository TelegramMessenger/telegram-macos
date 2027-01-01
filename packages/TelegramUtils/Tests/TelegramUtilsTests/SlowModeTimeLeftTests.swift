import SwiftSignalKit
import XCTest
@testable import TelegramUtils

final class SlowModeTimeLeftTests: XCTestCase {
    func testTheCountdownWakesWhenTheSecondChangesAndEndsWithTheWait() {
        let server: TimeInterval = 1_800_000_000
        for (moves, waits, shown): ([TimeInterval], [TimeInterval], [Int32?]) in [
            ([0.75, 1, 1], [0.75, 1, 1], [3, 2, 1, nil]), ([0.875, 1.25, 0.625], [0.75, 0.875, 0.625], [3, 2, 1, nil]),
            ([-10, 11.75, 1], [0.75, 0.75, 1], [3, 13, 1, nil]), ([4000], [0.75], [3, nil]),
        ] {
            var time = server + 0.25, asked: [TimeInterval] = [], sent: [Int32?] = [], ends = 0, wake = {}
            let countdown = SlowMode(validUntil: Int32(server) + 3).countdown(now: { time }, wait: { seconds in
                Signal { subscriber in
                    asked.append(seconds)
                    wake = subscriber.putCompletion
                    return EmptyDisposable
                }
            }).start(next: { sent.append($0) }, completed: { ends += 1 })
            for move in moves {
                time += move
                wake()
            }
            XCTAssertEqual(asked, waits)
            XCTAssertEqual(sent, shown)
            XCTAssertEqual(ends, 1)
            countdown.dispose()
        }
    }
}
