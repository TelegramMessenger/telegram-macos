import ChatDrawnRules
import Foundation
import PlatformServices
import XCTest

final class ChatDrawnRulesTests: XCTestCase {
    private final class Window: PlatformWindow {
        var hit: PlatformHost?
        var queriedPoints: [CGPoint] = []
        let frame = CGRect.zero
        let isKeyWindow = true
        let canBecomeKey = true
        let windowNumber = 1
        let backingScaleFactor: CGFloat = 1
        let visibleScreenFrame: CGRect? = nil
        let contentHost: PlatformHost? = nil
        let pointerLocation = CGPoint.zero
        let isExposed = true
        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { true }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
        func host(at point: CGPoint) -> PlatformHost? {
            queriedPoints.append(point)
            return hit
        }
    }

    private final class Host: PlatformHost {
        var frame = CGRect.zero
        let bounds = CGRect.zero
        let exposedBounds = CGRect.zero
        var isConcealed = false
        let isFlipped = false
        var hostWindow: PlatformWindow?
        weak var parentHost: PlatformHost?
        let subhosts: [PlatformHost] = []
        var alphaValue: CGFloat = 1
        var isHidden = false
        var offset = CGPoint.zero

        func isWithin(_ ancestor: PlatformHost) -> Bool {
            var current: PlatformHost? = self
            while let node = current {
                if node === ancestor { return true }
                current = node.parentHost
            }
            return false
        }

        func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint {
            XCTAssertNil(target)
            return CGPoint(x: point.x + offset.x, y: point.y + offset.y)
        }

        func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint { point }
        func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect { rect }
        func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect { rect }
        func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?) {}
        func removeFromSuperview() {}
        func deliver(_ event: PlatformInputEvent) {}
        func observeLayout(_ changed: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    }

    func testCacheReusesValuesSkipsNilAndEvictsAtLimit() {
        let cache = ChatLoomDrawnCache<String, Int>(limit: 2)
        var calls = 0
        XCTAssertEqual(cache.value("a") { calls += 1; return 10 }, 10)
        XCTAssertEqual(cache.value("a") { calls += 1; return 99 }, 10)
        XCTAssertEqual(calls, 1)

        XCTAssertNil(cache.value("missing") { calls += 1; return nil })
        XCTAssertEqual(cache.value("missing") { calls += 1; return 20 }, 20)
        XCTAssertEqual(calls, 3)

        XCTAssertEqual(cache.value("b") { calls += 1; return 30 }, 30)
        XCTAssertEqual(cache.value("a") { calls += 1; return 11 }, 11)
        XCTAssertEqual(calls, 5)
    }

    func testPointerExposureChecksConcealmentWindowAndDescendantHit() {
        let window = Window()
        let view = Host()
        view.hostWindow = window
        view.offset = CGPoint(x: 15, y: 25)
        let child = Host()
        child.parentHost = view
        let sibling = Host()

        window.hit = child
        XCTAssertTrue(chatLayerPointerIsExposed(view, at: CGPoint(x: 5, y: 7)))
        XCTAssertEqual(window.queriedPoints, [CGPoint(x: 20, y: 32)])

        window.hit = view
        XCTAssertTrue(chatLayerPointerIsExposed(view, at: .zero))

        window.hit = sibling
        XCTAssertFalse(chatLayerPointerIsExposed(view, at: .zero))

        window.hit = view
        view.isConcealed = true
        XCTAssertFalse(chatLayerPointerIsExposed(view, at: .zero))

        view.isConcealed = false
        view.hostWindow = nil
        XCTAssertFalse(chatLayerPointerIsExposed(view, at: .zero))
    }
}
