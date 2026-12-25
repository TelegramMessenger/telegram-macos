#if !os(macOS)
import Foundation
import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import LoomSignalBridge

private final class FakePage: HostedPage {
    let id: String
    let view = LoomHostView(frame: .zero)
    var pageHost: LoomHost { view }
    init(_ id: String) { self.id = id }
}

private final class FakePageStripSource: PageStripSource {
    var made: [String] = []
    var events: [String] = []

    func pageIdentifier(for object: Any) -> String { object as! String }
    func pageFrame(for object: Any) -> CGRect { CGRect(x: 0, y: 0, width: 320, height: 240) }

    func makePage(for identifier: String) -> HostedPage {
        made.append(identifier)
        return FakePage(identifier)
    }

    func prepare(_ page: HostedPage, for object: Any) {}
    func pageTransitionBegan() { events.append("began") }
    func pageSelectionChanged(to index: Int) { events.append("selected:\(index)") }
    func pageTransitionEnded() { events.append("ended") }
}

final class PortablePageStripTests: XCTestCase {
    private func makeStrip(cacheLimit: Int = 10) -> (LoomHostView, FakePageStripSource, PortablePageStrip) {
        let host = LoomHostView(frame: .zero), source = FakePageStripSource(), strip = PortablePageStrip()
        strip.install(in: host, source: source, cacheLimit: cacheLimit)
        strip.arrangedObjects = ["a", "b"]
        return (host, source, strip)
    }

    func testInvalidateVisiblePageKeepsItMountedUntilSelectionChanges() {
        let (host, source, strip) = makeStrip()
        strip.completeTransition()

        let initial = strip.selectedPage as? FakePage
        XCTAssertEqual(initial?.id, "a")
        XCTAssertTrue(source.events.isEmpty)
        XCTAssertEqual(host.subviews.count, 1)

        strip.invalidatePage("a")
        XCTAssertTrue(strip.selectedPage === initial)
        XCTAssertEqual(host.subviews.count, 1)

        strip.selectedIndex = 1
        XCTAssertEqual((strip.selectedPage as? FakePage)?.id, "b")
        strip.selectedIndex = 0
        let rebuilt = strip.selectedPage as? FakePage
        XCTAssertEqual(rebuilt?.id, "a")
        XCTAssertFalse(rebuilt === initial)
        XCTAssertEqual(source.made, ["a", "b", "a"])
    }

    func testInvalidateVisiblePageThenUpdatingArrangedObjectsReplacesView() {
        let (host, source, strip) = makeStrip()
        let initial = strip.selectedPage as? FakePage

        strip.invalidatePage("a")
        strip.arrangedObjects = ["a", "b", "c"]
        let updated = strip.selectedPage as? FakePage
        XCTAssertEqual(updated?.id, "a")
        XCTAssertFalse(updated === initial)
        XCTAssertEqual(source.made, ["a", "a"])
        XCTAssertEqual(host.subviews.count, 1)
        XCTAssertTrue(host.subviews.first === updated?.view)
    }

    func testCacheLimitOneEvictsPreviousPage() {
        let (host, source, strip) = makeStrip(cacheLimit: 1)
        strip.animateSelection(to: 1)
        XCTAssertEqual(source.events, ["began", "selected:1", "ended"])
        strip.selectedIndex = 0
        XCTAssertEqual(source.made, ["a", "b", "a"])
        XCTAssertEqual(host.subviews.count, 1)
    }

    func testLayerMountPlacementAndTint() {
        let layer = SimpleLayer(), frame = CGRect(x: 10, y: 20, width: 100, height: 80), mount = LayerMount(layer: layer, frame: frame)
        XCTAssertEqual(mount.frame, frame)
        XCTAssertEqual(mount.bounds, CGRect(x: 0, y: 0, width: 100, height: 80))
        XCTAssertFalse(mount.attached)
        XCTAssertTrue(layer.superlayer === mount.slot.view.layer)

        let container = SimpleLayer()
        mount.place(in: container)
        XCTAssertTrue(layer.superlayer === container)
        mount.place(in: nil)
        XCTAssertTrue(layer.superlayer === mount.slot.view.layer)

        XCTAssertEqual(mount.tint(PlatformColor(red: 0.2, green: 0.4, blue: 0.6), amount: 0.001), .zero)
        XCTAssertEqual(mount.tint(PlatformColor(red: 0.2, green: 0.4, blue: 0.6), amount: 2.0), SIMD4(0.2, 0.4, 0.6, 1.0))
        XCTAssertEqual(mount.tint(PlatformColor(space: .sRGB, components: [0.5, 1.0]), amount: 0.5), SIMD4(0.5, 0.5, 0.5, 0.5))
    }
}
#endif
