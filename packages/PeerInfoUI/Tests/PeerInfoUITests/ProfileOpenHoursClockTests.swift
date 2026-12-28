import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import PeerInfoUI

final class ProfileOpenHoursClockTests: XCTestCase {
    func testTheClockSaysANewMinuteOnceAndStopsWithItsSubscriber() {
        var time = 600.0
        var minutes: [Int] = []
        let watch = clockMinutes(every: 0.02, now: { Date(timeIntervalSince1970: time) }).start(next: { minutes.append($0) })
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(minutes, [10])
        time = 661
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(minutes, [10, 11])
        watch.dispose()
        time = 721
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(minutes, [10, 11])
    }
}
