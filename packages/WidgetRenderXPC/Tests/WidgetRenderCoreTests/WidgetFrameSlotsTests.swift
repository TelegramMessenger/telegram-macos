import XCTest
import WidgetRenderContract
import WidgetRenderCore

final class WidgetFrameSlotsTests: XCTestCase {
    private func ring() -> WidgetFrameSlots {
        var slots = WidgetFrameSlots()
        slots.reset(count: WidgetRenderLimits.initialSlots)
        return slots
    }

    private func free(_ slots: WidgetFrameSlots, inUse: Set<Int> = []) -> Int? {
        return slots.free { inUse.contains($0) }
    }

    func testBlockedUpdateSurvivesUntilASlotIsReclaimed() {
        var slots = ring()
        XCTAssertEqual(slots.decide(changed: false, available: 0), .draw(0))
        _ = slots.send(0)
        _ = slots.send(1)
        XCTAssertEqual(slots.decide(changed: false, available: nil), .unchanged)
        XCTAssertEqual(slots.decide(changed: true, available: nil), .blocked)
        XCTAssertTrue(slots.pending)
        XCTAssertEqual(slots.skipped, 1)
        XCTAssertTrue(slots.acknowledge(2))
        let available = free(slots)
        XCTAssertEqual(slots.decide(changed: false, available: available), .draw(0))
        _ = slots.send(0)
        XCTAssertFalse(slots.pending)
        XCTAssertEqual(slots.rendered, 3)
    }

    func testInvalidationAndResizeForceAnUnchangedLayerToDraw() {
        var slots = ring()
        _ = slots.send(0)
        XCTAssertEqual(slots.decide(changed: false, available: 1), .unchanged)
        slots.invalidate()
        XCTAssertEqual(slots.decide(changed: false, available: 1), .draw(1))
        _ = slots.send(1)
        slots.reset(count: 2)
        XCTAssertEqual(slots.decide(changed: false, available: 0), .draw(0))
        XCTAssertEqual(slots.rendered, 2)
    }

    func testAcknowledgedFrameStaysShownUntilTheNextOne() {
        var slots = ring()
        XCTAssertEqual(slots.send(0), 1)
        XCTAssertEqual(slots.send(1), 2)
        XCTAssertNil(free(slots))
        XCTAssertTrue(slots.acknowledge(1))
        XCTAssertNil(free(slots))
        XCTAssertTrue(slots.acknowledge(2))
        XCTAssertEqual(free(slots), 0)
        XCTAssertNil(free(slots, inUse: [0]))
    }

    func testAcknowledgementReclaimsSkippedFrames() {
        var slots = ring()
        XCTAssertEqual(slots.grow(), 2)
        for slot in 0 ..< 3 { XCTAssertEqual(slots.send(slot), slot + 1) }
        XCTAssertTrue(slots.acknowledge(3))
        XCTAssertEqual(free(slots), 0)
        XCTAssertEqual(free(slots, inUse: [0]), 1)
    }

    func testDuplicateStaleAndUnknownAcknowledgementsChangeNothing() {
        var slots = ring()
        XCTAssertFalse(slots.acknowledge(1))
        _ = slots.send(0)
        _ = slots.send(1)
        XCTAssertTrue(slots.acknowledge(2))
        for frame in [2, 1, 3, 0, -1, .min, .max] {
            XCTAssertFalse(slots.acknowledge(frame))
            XCTAssertEqual(free(slots), 0)
            XCTAssertNil(free(slots, inUse: [0]), "slot 1 is still shown")
        }
        XCTAssertEqual(slots.send(0), 3)
        XCTAssertFalse(slots.acknowledge(1), "slot 0 now holds frame 3")
        XCTAssertNil(free(slots))
    }

    func testDisconnectReclaimsOutstandingSlotsAndKeepsTheSequence() {
        var slots = ring()
        _ = slots.send(0)
        _ = slots.send(1)
        XCTAssertNil(free(slots))
        slots.reset(count: 0)
        XCTAssertEqual(slots.count, 0)
        XCTAssertNil(slots.grow())
        XCTAssertFalse(slots.acknowledge(2))
        slots.reset(count: WidgetRenderLimits.initialSlots)
        XCTAssertFalse(slots.acknowledge(1))
        XCTAssertEqual(free(slots), 0)
        XCTAssertEqual(slots.send(0), 3)
        XCTAssertEqual(free(slots), 1)
    }

    func testGrowthAndTrimmingKeepTheShownSlot() {
        var slots = ring()
        XCTAssertNil(slots.trimToShown())
        XCTAssertEqual(slots.grow(), 2)
        XCTAssertEqual(slots.grow(), 3)
        XCTAssertNil(slots.grow())
        _ = slots.send(2)
        XCTAssertNil(slots.trimToShown())
        XCTAssertTrue(slots.acknowledge(1))
        XCTAssertEqual(slots.trimToShown(), 2)
        XCTAssertEqual(slots.count, 1)
        XCTAssertNil(free(slots))
        XCTAssertNil(slots.trimToShown())
        XCTAssertEqual(slots.grow(), 1)
        XCTAssertEqual(free(slots), 1)
    }
}
