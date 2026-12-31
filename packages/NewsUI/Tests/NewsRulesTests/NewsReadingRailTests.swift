import NewsRules
import XCTest

final class NewsReadingRailTests: XCTestCase {
    private func reading(_ identity: String, _ fraction: Double = 0, jumps: Bool = false, snaps: Bool = false) -> NewsReading {
        NewsReading(identity: identity, fraction: fraction, page: nil, jumps: jumps, snaps: snaps)
    }

    func testAnUnplacedListWaitsForNoTab() {
        var tabs = NewsReadingTabs()
        XCTAssertTrue(tabs.isPending)
        XCTAssertFalse(tabs.waits(on: 0))
        XCTAssertNil(tabs.savedOffset(on: 0))
        tabs.placed(on: 0)
        XCTAssertFalse(tabs.isPending)
        tabs.expect()
        XCTAssertTrue(tabs.isPending)
        XCTAssertFalse(tabs.waits(on: 1))
        XCTAssertNil(tabs.savedOffset(on: 0))
    }

    func testATabComesBackToItsOffsetOnce() {
        var tabs = NewsReadingTabs()
        tabs.placed(on: 0)
        tabs.willSwitch(to: 1, offset: 120)
        XCTAssertTrue(tabs.isPending)
        XCTAssertTrue(tabs.waits(on: 0))
        XCTAssertFalse(tabs.waits(on: 1))
        XCTAssertEqual(tabs.savedOffset(on: 1), 0)
        XCTAssertNil(tabs.savedOffset(on: 1))
        tabs.placed(on: 1)
        tabs.willSwitch(to: 0, offset: 40)
        XCTAssertEqual(tabs.savedOffset(on: 0), 120)
        tabs.willSwitch(to: 0, offset: 7)
        XCTAssertNil(tabs.savedOffset(on: 0))
        tabs.willSwitch(to: 1, offset: 9)
        XCTAssertEqual(tabs.savedOffset(on: 1), 40)
        tabs.placed(on: 1)
        tabs.expect()
        XCTAssertFalse(tabs.waits(on: 0))
        XCTAssertNil(tabs.savedOffset(on: 1))
        tabs.willSwitch(to: 0, offset: nil)
        XCTAssertEqual(tabs.savedOffset(on: 0), 120)
    }

    func testAnOffsetIsKeptOnlyForAPlacedTabThatIsLeft() {
        var tabs = NewsReadingTabs()
        tabs.placed(on: 0)
        tabs.willSwitch(to: 0, offset: 99)
        XCTAssertEqual(tabs.savedOffset(on: 0), 0)
        tabs.willSwitch(to: 1, offset: 70)
        tabs.willSwitch(to: 0, offset: 80)
        XCTAssertEqual(tabs.savedOffset(on: 0), 0)
        tabs.placed(on: 0)
        tabs.willSwitch(to: 1, offset: nil)
        tabs.placed(on: 1)
        tabs.willSwitch(to: 0, offset: 1)
        XCTAssertEqual(tabs.savedOffset(on: 0), 0)
    }

    func testAForgottenReadingWaitsForNoTabButKeepsTheOffsets() {
        var tabs = NewsReadingTabs()
        tabs.placed(on: 0)
        tabs.willSwitch(to: 1, offset: 120)
        tabs.forget()
        XCTAssertTrue(tabs.isPending)
        XCTAssertFalse(tabs.waits(on: 0))
        XCTAssertNil(tabs.savedOffset(on: 1))
        tabs.willSwitch(to: 0, offset: 5)
        XCTAssertEqual(tabs.savedOffset(on: 0), 120)
        tabs.placed(on: 0)
        tabs.forget()
        XCTAssertTrue(tabs.isPending)
    }

    private func take(_ relay: inout NewsReadingRelay, _ reading: NewsReading, at now: TimeInterval) -> (sends: Bool, follow: NewsReadingRelay.Follow) {
        let taken = relay.take(reading, at: now)
        if taken.sends { relay.sent = reading }
        return taken
    }

    func testOnlyAChangedReadingIsSentAndEveryOneIsFollowed() {
        var relay = NewsReadingRelay()
        let steps: [(NewsReading, Bool)] = [(reading("a", 0.5), true), (reading("a", 0.5), false), (reading("a", 0.75), true), (reading("b", 0.75), true)]
        for (index, (reading, sends)) in steps.enumerated() {
            let taken = take(&relay, reading, at: 0)
            XCTAssertEqual(taken.sends, sends, "\(index)")
            XCTAssertEqual(taken.follow, .glide, "\(index)")
        }
    }

    func testAJumpIsAlwaysSentAndHoldsTheListWhileItRuns() {
        var relay = NewsReadingRelay()
        relay.sent = reading("a", 0.5)
        let steps: [(NewsReading, TimeInterval, Bool, NewsReadingRelay.Follow)] = [
            (reading("a", 0.5, jumps: true), 100, true, .jump), (reading("a", 0.75), 100.125, false, .none), (reading("b", 0), 100.1875, true, .none),
            (reading("b", 0.25), 100.25, true, .glide), (reading("b", 0.25), 101, false, .glide), (reading("b", 0.5), 101, true, .glide),
        ]
        for (index, (reading, now, sends, follow)) in steps.enumerated() {
            let taken = take(&relay, reading, at: now)
            XCTAssertEqual(taken.sends, sends, "\(index)")
            XCTAssertEqual(taken.follow, follow, "\(index)")
        }
        XCTAssertEqual(NewsReadingRelay.jumpDuration, 0.25)
    }

    func testAReadingSnapsUntilASnappedOneWasSentForThePost() {
        var relay = NewsReadingRelay()
        XCTAssertTrue(relay.snaps(nil))
        XCTAssertTrue(relay.snaps(reading("a")))
        relay.sent = reading("a")
        XCTAssertTrue(relay.snaps(reading("a")))
        relay.sent = reading("a", snaps: true)
        XCTAssertFalse(relay.snaps(reading("a", 0.5)))
        XCTAssertTrue(relay.snaps(reading("b")))
        XCTAssertTrue(relay.snaps(nil))
    }
}
