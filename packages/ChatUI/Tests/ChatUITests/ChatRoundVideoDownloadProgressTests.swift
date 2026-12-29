import TelegramCore
import SwiftSignalKit
import XCTest
@testable import ChatUI

final class ChatRoundVideoDownloadProgressTests: XCTestCase {
    func testStatusUpdatesStartOnlyOneFadeAndIgnoreInterruptedCompletion() {
        let statuses = ValuePipe<(EngineMediaResourceStatus, Double)>()
        var progress = ChatLoomDrawnAudioLive.RoundDownloadProgress.absent
        var starts: [Double] = []
        let disposable = statuses.signal().start(next: { statusAndTime in
            let (status, time) = statusAndTime
            if progress.update(status, at: time) {
                starts.append(time)
            }
        })
        defer { disposable.dispose() }

        statuses.putNext((.Local, 0))
        XCTAssertEqual(progress, .absent)

        statuses.putNext((.Remote(progress: 0), 1))
        statuses.putNext((.Local, 2))
        statuses.putNext((.Local, 3))
        XCTAssertEqual(progress.completionTime, 2)

        statuses.putNext((.Fetching(isActive: true, progress: 0.35), 4))
        statuses.putNext((.Remote(progress: 0.35), 5))
        XCTAssertEqual(progress, .visible)
        XCTAssertFalse(progress.finish(2))

        statuses.putNext((.Fetching(isActive: true, progress: 0.35), 6))
        statuses.putNext((.Paused(progress: 0.35), 7))
        statuses.putNext((.Local, 8))
        XCTAssertEqual(starts, [2, 8])
        XCTAssertFalse(progress.finish(2))
        XCTAssertEqual(progress.completionTime, 8)
        XCTAssertTrue(progress.finish(8))

        statuses.putNext((.Local, 9))
        XCTAssertEqual(progress, .absent)
        XCTAssertEqual(starts, [2, 8])
    }
}
