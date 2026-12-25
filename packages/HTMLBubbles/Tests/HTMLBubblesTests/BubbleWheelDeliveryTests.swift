#if !os(macOS)
import Foundation
import LoomCore
import LoomNavigation
import LoomSignalBridge
import LoomUI
import XCTest
@testable import HTMLBubbles

final class BubbleWheelDeliveryTests: WidgetTestCase {
    func testAWheelTurnOverABubbleReachesTheParentOnce() throws {
        let window = PortableWindow(size: CGSize(width: 300, height: 200)), parent = Receiver(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        let bubble = try XCTUnwrap(HTMLInteractiveBubble())
        window.root.addSubview(parent)
        parent.addSubview(bubble.view)
        bubble.view.frame = parent.bounds
        _ = window.send(HandedOnEvent(.scroll, at: CGPoint(x: 150, y: 100), in: window))
        XCTAssertEqual(parent.received, [.scroll])
    }
}

private final class HandedOnEvent: LoomInputEvent {
    let eventKind: LoomEventKind
    let eventWindow: LoomHostWindow?
    let locationInWindow: CGPoint
    let eventPhase: LoomEventPhase = [], eventMomentum: LoomEventPhase = [], eventModifiers: LoomModifierFlags = []
    let rawScrollDelta: (x: Double, y: Double, count: Int) = (0, -10, 1)
    let timestamp: TimeInterval = 0, eventNumber = 0, clickCount = 1, keyCode: UInt16 = 0
    let deltaX: CGFloat = 0, deltaY: CGFloat = 0, scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = -10, magnification: CGFloat = 0, rotation: Float = 0
    let hasPreciseScrollingDeltas = true, isDirectionInvertedFromDevice = false, isARepeat = false
    let characters: String? = nil, charactersIgnoringModifiers: String? = nil

    init(_ kind: LoomEventKind, at point: CGPoint, in window: LoomHostWindow) { (eventKind, locationInWindow, eventWindow) = (kind, point, window) }
}

private final class Receiver: LoomHostView {
    var received: [LoomEventKind] = []
    override func deliver(_ event: LoomInputEvent) { received.append(event.eventKind) }
}
#endif
