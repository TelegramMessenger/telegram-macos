import ChatDrawnRules
import Foundation
import PlatformServices
import XCTest

final class ChatDrawnRulesTests: XCTestCase {
    private final class Window: HeadlessWindow {
        var hit: PlatformHost?
        var queriedPoints: [CGPoint] = []

        override func host(at point: CGPoint) -> PlatformHost? {
            queriedPoints.append(point)
            return hit
        }
    }

    private final class Host: HeadlessHost {
        var offset = CGPoint.zero
        private var concealed = false
        override var isConcealed: Bool { get { concealed } set { concealed = newValue } }

        override func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint {
            XCTAssertNil(target)
            return CGPoint(x: point.x + offset.x, y: point.y + offset.y)
        }
    }

    func testCacheReusesValuesSkipsNilAndEvictsAtLimit() {
        let cache = MemoryCache<String, Int>(maximumCount: 2)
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

    func testAFullCacheKeepsThePartsInUse() {
        let cache = MemoryCache<Int, Int>(maximumCount: 32)
        var drawn: [Int: Int] = [:]
        for message in 0 ..< 200 {
            for part in Array(-8 ..< 0) + [message] { XCTAssertEqual(cache.value(part) { drawn[part, default: 0] += 1; return part }, part) }
        }
        XCTAssertEqual(drawn.count, 208)
        XCTAssertEqual(drawn.filter { $0.value > 1 }.map(\.key).sorted(), [])
        XCTAssertEqual(cache.count, 32)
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
