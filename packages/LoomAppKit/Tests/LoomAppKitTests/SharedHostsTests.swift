import AppKit
import XCTest
@testable import LoomAppKit

final class SharedHostsTests: XCTestCase {
    private final class ForeignLayer: LoomHostLayer {
        var frame = CGRect.zero
        var bounds = CGRect.zero
        var isHidden = false
        func removeFromSuperlayer() {}
    }

    private final class Owned {}

    private func makeWindow() -> Window {
        let window = Window(contentRect: CGRect(x: 100, y: 150, width: 200, height: 160), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    func testAFlightThatCannotStartStillCompletes() {
        let window = makeWindow()
        defer { window.close() }
        var finished = 0
        XCTAssertNil(window.fly(ForeignLayer(), from: .zero, to: CGPoint(x: 50, y: 50)) { _ in finished += 1 })
        XCTAssertEqual(finished, 1)
    }

    func testAFlightCompletesOnce() {
        let window = makeWindow(), layer = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 10, height: 10)), done = expectation(description: "landed")
        defer { window.close() }
        XCTAssertNotNil(window.fly(layer, from: .zero, to: CGPoint(x: 50, y: 50)) { _ in done.fulfill() })
        wait(for: [done], timeout: 5)
    }

    func testAnAccessoryGoesWithItsHost() throws {
        weak var released: Owned?
        try autoreleasepool {
            let url = try XCTUnwrap(Bundle.module.url(forResource: "window.layout", withExtension: "loomb", subdirectory: "Loom"))
            let view = LoomPlatformView.openPage(document: try Document(data: Data(contentsOf: url), limits: .bundled), frame: .zero), accessory = Owned()
            released = accessory
            XCTAssertNil(Hosts.current.accessory(of: view))
            Hosts.current.attach(accessory, to: view)
            XCTAssertTrue(Hosts.current.accessory(of: view) === accessory)
        }
        XCTAssertNil(released)
    }

    func testTheVisibleShareIsTheOneOfVisibleRectInNestedClips() throws {
        let window = makeWindow()
        defer { window.close() }
        func clipping(_ view: NSView, in parent: NSView) {
            parent.addSubview(view)
            view.wantsLayer = true
            view.layer?.masksToBounds = true
            if #available(macOS 14.0, *) { view.clipsToBounds = true }
        }
        let outer = View(frame: CGRect(x: 10, y: 10, width: 120, height: 100)), scroll = NSScrollView(frame: CGRect(x: 15, y: 20, width: 90, height: 95))
        let page = View(frame: CGRect(x: 0, y: 0, width: 90, height: 400)), row = View(frame: CGRect(x: 10, y: 40, width: 60, height: 70)), cell = View(frame: .zero)
        clipping(outer, in: try XCTUnwrap(window.contentView))
        clipping(scroll, in: outer)
        scroll.documentView = page
        clipping(row, in: page)
        clipping(cell, in: row)
        var shares: Set<CGFloat> = []
        for offset in stride(from: CGFloat(0), through: 120, by: 30) {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: offset))
            for x in stride(from: CGFloat(-30), through: 70, by: 25) {
                for y in stride(from: CGFloat(-30), through: 80, by: 22) {
                    cell.frame = CGRect(x: x, y: y, width: 40, height: 40)
                    let shown = cell.visibleRect.intersection(cell.bounds), share = shown.isEmpty ? 0 : shown.width * shown.height / 1600
                    XCTAssertEqual(cell.visibleFraction, share, accuracy: 1e-6, "scrolled \(offset), cell at \(x), \(y)")
                    shares.insert(share)
                }
            }
        }
        XCTAssertTrue(shares.count > 10 && shares.contains(0) && shares.contains(1))
    }

    func testAMountedLayerMovesBetweenItsSlotAndAContainer() {
        let layer = SimpleLayer(), mount = LayerMount(layer: layer, frame: CGRect(x: 1, y: 2, width: 30, height: 40)), container = SimpleLayer()
        XCTAssertTrue(mount.frame == CGRect(x: 1, y: 2, width: 30, height: 40) && !mount.attached)
        XCTAssertTrue(layer.superlayer === mount.slot.view.layer && mount.slot.view.layer?.masksToBounds == false)
        mount.place(in: container)
        XCTAssertTrue(layer.superlayer === container)
        XCTAssertEqual(mount.tint(PlatformColor(red: 1, green: 0, blue: 0, alpha: 1), amount: 2), SIMD4(1, 0, 0, 1))
        XCTAssertEqual(mount.tint(PlatformColor(red: 1, green: 0, blue: 0, alpha: 1), amount: 0), .zero)
    }
}
