#if !os(macOS)
import Foundation
import LoomCore
import LoomNavigation
import LoomSignalBridge
import LoomUI
import PlatformServices
import XCTest
@testable import HTMLBubbles

final class BubbleWheelDeliveryTests: WidgetTestCase {
    func testAWheelTurnOverABubbleReachesTheParentOnce() throws {
        let window = PortableWindow(size: CGSize(width: 300, height: 200)), parent = Receiver(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        let bubble = try XCTUnwrap(HTMLInteractiveBubble())
        window.root.addSubview(parent)
        parent.addSubview(bubble.view)
        bubble.view.frame = parent.bounds
        window.sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.scroll.mask, kind: .scroll, hostWindow: window, scrollingDeltaY: -10, hasPreciseScrollingDeltas: true, location: CGPoint(x: 150, y: 100)))
        XCTAssertEqual(parent.received, [.scroll])
    }
}

private final class Receiver: LoomHostView {
    var received: [LoomEventKind] = []
    override func deliver(_ event: LoomInputEvent) { received.append(event.eventKind) }
}
#endif
