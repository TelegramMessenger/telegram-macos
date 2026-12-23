import HTMLBubblePolicy
import XCTest

final class HTMLBubbleWheelTests: XCTestCase {
    private final class Target {
        let name: String
        init(_ name: String) { self.name = name }
    }

    private let wheel = HTMLBubbleWheel<Int>()
    private let renderer = Target("renderer")
    private var decisions: [Int] = []
    private var hits: [Int] = []
    private var deliveries: [String] = []

    private func send(_ event: Int, _ route: String?, single: Bool = false, starts: Bool = false, inside: Bool = true,
                      enabled: Bool = true, hit: Target? = nil, onDelivery: (Int) -> Void = { _ in }) {
        wheel.route(event, single: single, starts: starts, enabled: enabled, inside: inside, decide: {
            decisions.append(event)
            return route
        }, horizontalTarget: {
            hits.append(event)
            return hit
        }, deliver: { event, target in
            deliveries.append("\(event):\((target as? Target)?.name ?? "parent")")
            onDelivery(event)
        })
    }

    func testWaitingEventsFollowTheDecidingHitAndContinueOutside() {
        send(1, "wait", starts: true)
        send(2, "wait")
        XCTAssertTrue(deliveries.isEmpty)
        send(3, "horizontal", inside: false, hit: renderer)
        send(4, "continue", inside: false)
        XCTAssertEqual(deliveries, ["1:renderer", "2:renderer", "3:renderer", "4:renderer"])
        XCTAssertEqual(hits, [3])
        XCTAssertEqual(decisions, [1, 2, 3, 4])
    }

    func testParentAndMissingHitFlushInOrderAndForgetThePreviousTarget() {
        send(1, "horizontal", starts: true, hit: renderer)
        send(2, "wait", starts: true)
        send(3, "parent")
        send(4, "continue")
        send(5, "wait", starts: true)
        send(6, "horizontal")
        send(7, nil)
        XCTAssertEqual(deliveries, ["1:renderer", "2:parent", "3:parent", "4:parent", "5:parent", "6:parent", "7:parent"])
        XCTAssertEqual(hits, [1, 6])
    }

    func testSingleEventDoesNotStealTheGestureOrDrainItsQueue() {
        let other = Target("other")
        send(1, "horizontal", hit: renderer)
        send(2, "horizontal", single: true, hit: other)
        send(3, "continue")
        send(4, "wait", starts: true)
        send(5, "parent", single: true)
        send(6, "horizontal", hit: other)
        XCTAssertEqual(deliveries, ["1:renderer", "2:other", "3:renderer", "5:parent", "4:other", "6:other"])
    }

    func testOutsideStartsSinglesAndDisabledRoutingBypassTheDocument() {
        send(1, "horizontal", inside: false, hit: renderer)
        send(2, "wait", starts: true)
        send(3, "horizontal", starts: true, inside: false, hit: renderer)
        send(4, "horizontal", single: true, inside: false, hit: renderer)
        send(5, "horizontal", enabled: false, hit: renderer)
        send(6, "parent")
        XCTAssertEqual(decisions, [2, 6])
        XCTAssertTrue(hits.isEmpty)
        XCTAssertEqual(deliveries, ["1:parent", "3:parent", "4:parent", "5:parent", "2:parent", "6:parent"])
    }

    func testTheGestureDoesNotRetainTheRenderer() {
        weak var weakTarget: Target?
        do {
            let transient = Target("transient")
            weakTarget = transient
            send(1, "horizontal", hit: transient)
        }
        XCTAssertNil(weakTarget)
        send(2, "continue", inside: false)
        send(3, "continue")
        XCTAssertEqual(decisions, [1, 3])
        XCTAssertEqual(deliveries, ["1:transient", "2:parent", "3:parent"])
    }

    func testRendererReentryGoesToParentAndResetTakesEffectDuringReplay() {
        send(1, "wait")
        send(2, "wait")
        send(3, "horizontal", hit: renderer) { event in
            if event == 1 { self.send(4, "horizontal", hit: self.renderer) }
            if event == 2 { self.wheel.reset() }
        }
        send(5, "continue", inside: false)
        send(6, "wait")
        wheel.reset()
        send(7, "horizontal", hit: renderer)
        XCTAssertEqual(decisions, [1, 2, 3, 6, 7])
        XCTAssertEqual(deliveries, ["1:renderer", "4:parent", "2:renderer", "3:parent", "5:parent", "7:renderer"])
    }
}
