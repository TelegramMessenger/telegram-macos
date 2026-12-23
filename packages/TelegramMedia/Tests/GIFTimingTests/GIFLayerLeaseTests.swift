import GIFTiming
import XCTest

final class GIFLayerLeaseTests: XCTestCase {
    private final class Layer {
        var operations: [String] = []
    }

    private final class Display {
        let lease: GIFLayerLease<Layer>

        init(schedule: @escaping (@escaping () -> Void) -> Void) {
            lease = GIFLayerLease(
                layer: Layer(),
                schedule: schedule,
                flush: { $0.operations.append("flush") },
                resetTransform: { $0.operations.append("reset") }
            )
        }
    }

    func testOnlyTheLastOwnerSchedulesCleanup() throws {
        var pending: [() -> Void] = []
        var display: Display? = Display { pending.append($0) }
        var manager = display
        let layer = try XCTUnwrap(display?.lease.layer)
        display = nil
        XCTAssertTrue(manager?.lease.layer === layer)
        XCTAssertTrue(pending.isEmpty)
        manager = nil
        XCTAssertTrue(layer.operations.isEmpty)
        XCTAssertEqual(pending.count, 1)
        pending.forEach { $0() }
        XCTAssertEqual(layer.operations, ["flush", "reset"])
    }

    func testQueuedCleanupKeepsTheLayerAliveWithoutRetainingTheDisplay() {
        var pending: (() -> Void)?
        weak var owner: Display?
        weak var layer: Layer?
        do {
            let display = Display { pending = $0 }
            owner = display
            layer = display.lease.layer
        }
        XCTAssertNil(owner)
        XCTAssertNotNil(layer)
        pending?()
        XCTAssertEqual(layer?.operations, ["flush", "reset"])
        pending = nil
        XCTAssertNil(layer)
    }
}
