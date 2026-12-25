import NewsRules
import XCTest

final class NewsReadingRailTests: XCTestCase {
    private func reading(_ identity: String, _ fraction: Double = 0, jumps: Bool = false, snaps: Bool = false) -> NewsReading {
        NewsReading(identity: identity, fraction: fraction, page: nil, jumps: jumps, snaps: snaps)
    }

    private func runs(_ list: [(first: Int, last: Int, top: CGFloat)], identities: [String?]? = nil, postCount: Int = 10) -> NewsReadingRuns? {
        NewsReadingRuns(version: 3, runs: list.map { .init(first: $0.first, last: $0.last, top: $0.top, key: "from \($0.first)") },
                        identities: identities ?? (0 ..< 10).map { "p\($0)" }, postCount: postCount, rowHeight: 50)
    }

    private let sample: [(first: Int, last: Int, top: CGFloat)] = [(0, 2, 4), (3, 3, 54), (5, 8, 134)]

    func testThePlaceMovesFromOnePillToTheNextWhileItsPostsAreRead() throws {
        let runs = try XCTUnwrap(runs(sample))
        XCTAssertEqual(runs.version, 3)
        let expected: [(String, Double, ordinal: Int, top: CGFloat, follow: CGFloat)] = [
            ("p0", 0, 0, 4, 4), ("p1", 0.5, 1, 4, 29), ("p2", 1, 2, 4, 54), ("p3", 0, 3, 54, 54), ("p3", 0.5, 3, 54, 74), ("p5", 0, 5, 134, 134), ("p7", 0.5, 7, 134, 159),
        ]
        for (identity, fraction, ordinal, top, follow) in expected {
            let placement = try XCTUnwrap(runs.placement(reading(identity, fraction)), identity)
            XCTAssertEqual(placement.ordinal, ordinal, identity)
            XCTAssertEqual(placement.top, top, identity)
            XCTAssertEqual(placement.follow, follow, identity)
        }
    }

    func testTheReadPartOfAPostStaysBetweenItsEdges() throws {
        let runs = try XCTUnwrap(runs(sample))
        XCTAssertEqual(runs.placement(reading("p3", -2))?.follow, 54)
        XCTAssertEqual(runs.placement(reading("p3", 7))?.follow, runs.placement(reading("p3", 1))?.follow)
    }

    func testPostsOutsideEveryRunHaveNoPlace() throws {
        let runs = try XCTUnwrap(runs(sample))
        for identity in ["p4", "p9", "gone"] {
            XCTAssertNil(runs.placement(reading(identity)), identity)
            XCTAssertNil(runs.run(identity: identity), identity)
        }
        let late = try XCTUnwrap(self.runs([(2, 4, 4)]))
        XCTAssertNil(late.placement(reading("p1")))
        XCTAssertEqual(late.placement(reading("p2"))?.top, 4)
    }

    func testARunIsFoundByAnyOfItsPosts() throws {
        let runs = try XCTUnwrap(runs(sample))
        XCTAssertEqual(["p0", "p2", "p3", "p5", "p8"].map { runs.run(identity: $0)?.key }, ["from 0", "from 0", "from 3", "from 5", "from 5"])
    }

    func testARepeatedPostCountsOnceAndPostsWithoutAnIdentityAreSkipped() throws {
        let runs = try XCTUnwrap(runs(sample, identities: ["a", nil, "b", "a", nil, "c"]))
        XCTAssertEqual(["a", "b", "c"].map { runs.placement(reading($0))?.ordinal }, [0, 2, 5])
    }

    func testTheLastRunEndsWithTheLastPost() throws {
        let ended = try XCTUnwrap(runs([(5, 8, 100)], postCount: 6))
        XCTAssertEqual(ended.placement(reading("p7"))?.follow, 150)
        let empty = try XCTUnwrap(runs([(5, 8, 100)], postCount: 5))
        XCTAssertEqual(empty.placement(reading("p5", 0.5))?.follow, 100)
    }

    func testThereAreNoRunsWithoutPostsOrChannels() {
        XCTAssertNil(runs([]))
        XCTAssertNil(runs(sample, postCount: 0))
        XCTAssertNil(runs(sample, postCount: -1))
        XCTAssertNotNil(runs(sample, postCount: 1))
    }

    private func placement(top: CGFloat) throws -> NewsReadingRuns.Placement {
        try XCTUnwrap(runs([(0, 9, top)])?.placement(reading("p0")))
    }

    func testTheListFollowsThePlaceAboveItsMiddle() throws {
        func offset(_ top: CGFloat, height: CGFloat = 600, content: CGFloat = 2000) throws -> CGFloat? {
            NewsReadingViewport(offset: 100, height: height, topInset: 50, bottomInset: 30, contentHeight: content)?.followOffset(try placement(top: top))
        }
        XCTAssertEqual(try XCTUnwrap(offset(500)), 315, accuracy: 1e-9)
        XCTAssertEqual(try offset(4), 0)
        XCTAssertEqual(try offset(1900), 1400)
        XCTAssertEqual(try offset(500, content: 800), 200)
        XCTAssertEqual(try offset(500, content: 300), 0)
        XCTAssertNil(try offset(500, height: 80))
        XCTAssertNil(try offset(500, height: 60))
        XCTAssertNotNil(try offset(500, height: 81))
    }

    func testAnEdgeShowsOnlyWhereThePillIsOutOfSight() throws {
        let viewport = try XCTUnwrap(NewsReadingViewport(offset: 100, height: 600, topInset: 50, bottomInset: 30, contentHeight: 2000))
        let edges = try [76, 77, 300, 597, 598].map { viewport.edge(try placement(top: $0)) }
        XCTAssertEqual(edges, [.above, nil, nil, nil, .below])
        XCTAssertEqual([NewsReadingEdge.above, .below].map(\.rawValue), ["above", "below"])
        XCTAssertEqual(NewsReadingViewport.pillInset, 4)
        XCTAssertNil(NewsReadingViewport(offset: 100, height: 80, topInset: 50, bottomInset: 30, contentHeight: 2000))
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
