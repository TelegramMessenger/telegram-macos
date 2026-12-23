import XCTest
@testable import HeaderStackFacts

final class HeaderStackFactsTests: XCTestCase {
    private let slots = [
        HeaderStackSlot(key: "b", kind: "search", tags: "tag", height: 32),
        HeaderStackSlot(key: "a", kind: "main", height: 24),
    ]
    private let bounds = HeaderStackBounds(x: 12, y: 4, width: 320, height: 40)
    private let motion = HeaderStackMotion(duration: 0.25, curve: "spring")

    func testEmptySlotsHideTheStackAndItsMotion() {
        let facts = HeaderStackFacts(slots: [], bounds: bounds, motion: motion, animated: true)
        XCTAssertFalse(facts.isVisible)
        XCTAssertEqual(facts.visibleSlots, [])
        XCTAssertNil(facts.visibleBounds)
        XCTAssertEqual(facts.visibleMotion, .none)
        XCTAssertTrue(facts.animated)
    }

    func testNilFrameHidesTheStack() {
        let facts = HeaderStackFacts(slots: slots, bounds: nil, motion: motion, animated: false)
        XCTAssertEqual(facts, HeaderStackFacts())
        XCTAssertFalse(facts.isVisible)
        XCTAssertEqual(facts.visibleSlots, [])
        XCTAssertNil(facts.visibleBounds)
        XCTAssertEqual(facts.visibleMotion, .none)
        XCTAssertFalse(facts.animated)
    }

    func testZeroAndNegativeHeightHideTheStack() {
        for height in [0.0, -1.0] {
            let facts = HeaderStackFacts(slots: slots, bounds: HeaderStackBounds(x: 0, y: 0, width: 320, height: height), motion: motion, animated: false)
            XCTAssertEqual(facts, HeaderStackFacts(), "height \(height)")
            XCTAssertFalse(facts.isVisible, "height \(height)")
            XCTAssertEqual(facts.visibleSlots, [], "height \(height)")
            XCTAssertNil(facts.visibleBounds, "height \(height)")
            XCTAssertEqual(facts.visibleMotion, .none, "height \(height)")
        }
    }

    func testPopulatedStackKeepsSlotOrderAndBounds() {
        let facts = HeaderStackFacts(slots: slots, bounds: bounds, motion: motion, animated: true)
        XCTAssertTrue(facts.isVisible)
        XCTAssertEqual(facts.visibleSlots, slots)
        XCTAssertEqual(facts.visibleSlots.map(\.key), ["b", "a"])
        XCTAssertEqual(facts.visibleBounds, bounds)
        XCTAssertEqual(facts.visibleMotion, motion)
        XCTAssertTrue(facts.animated)
    }

    func testClearingAPopulatedStackClearsItsMotion() {
        let populated = HeaderStackFacts(slots: slots, bounds: bounds, motion: motion, animated: true)
        XCTAssertEqual(populated.visibleSlots, slots)
        XCTAssertEqual(populated.visibleMotion, motion)
        let cleared = HeaderStackFacts(slots: [], bounds: populated.bounds, motion: populated.motion, animated: populated.animated)
        XCTAssertEqual(cleared, HeaderStackFacts(animated: true))
        XCTAssertNotEqual(cleared, HeaderStackFacts(animated: false))
        XCTAssertEqual(cleared.motion, .none)
        XCTAssertEqual(cleared.visibleSlots, [])
        XCTAssertEqual(cleared.visibleMotion, .none)
        XCTAssertNil(cleared.visibleBounds)
    }

    func testPendingRequestsWithADifferentCountAreNotEqual() {
        XCTAssertFalse(HeaderPendingRequests.same(2, ["a", "b"], 1, ["a", "b"]))
        XCTAssertTrue(HeaderPendingRequests.same(2, ["a", "b"], 2, ["a", "b"]))
    }

    func testPendingRequestsWithDifferentImportersAreNotEqual() {
        XCTAssertFalse(HeaderPendingRequests.same(2, ["a", "b"], 2, ["b"]))
        XCTAssertFalse(HeaderPendingRequests.same(1, ["a"], 1, ["b"]))
    }
}
