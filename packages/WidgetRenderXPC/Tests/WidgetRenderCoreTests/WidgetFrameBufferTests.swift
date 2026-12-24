import PlatformServices
import WidgetRenderContract
@_spi(WidgetRenderServer) import WidgetRenderCore
import XCTest

final class WidgetFrameBufferTests: XCTestCase {
    private final class Surface: WidgetSurfaceStorage {
        let width: Int
        let height: Int
        var bytesPerRow: Int { width * 4 }
        var allocationSize: Int { bytesPerRow * height }
        let pixelFormat = WidgetSurfaceLayout.bgraPixelFormat
        let bytesPerElement = 4
        let planeCount = 0
        var busy = false

        init(_ width: Int, _ height: Int) { (self.width, self.height) = (width, height) }
        func removeAllAttachments() { XCTFail("Local frame") }
        func setWidgetSRGB() {}
    }

    private final class Targets: PlatformLayerTargets, PlatformLayerTarget, PlatformLayerRenderer {
        var failAt: Int?
        var made = 0
        var queued: (() -> Void)?
        var deferFrame = false
        var readback = false
        var cleared = true

        func makeTarget(surface: AnyObject) -> PlatformLayerTarget? {
            made += 1
            return made == failAt ? nil : self
        }

        func makePlaceholder() -> PlatformLayerTarget? { nil }
        func makeRenderer(root: AnyObject) -> PlatformLayerRenderer { self }
        var nextFrameTime: TimeInterval { .infinity }
        func target(_ target: PlatformLayerTarget) {}
        func place(_ root: AnyObject, in bounds: CGRect) -> Bool { false }
        func begin() -> Bool { false }
        func end(drawing bounds: CGRect?) {}
        func clear() -> Bool { cleared }
        func enqueueCompletion(readback: Bool, _ completion: @escaping () -> Void) -> Bool {
            self.readback = readback
            if deferFrame { queued = completion }
            return deferFrame
        }

        func finish() {
            let callback = queued
            queued = nil
            callback?()
        }
    }

    func testFailedResizeAndGrowthKeepShownFrameAndReleasePartialAllocation() throws {
        let targets = Targets()
        weak var partial: Surface?
        var attempts = 0
        let buffers = WidgetFrameBuffers(targets: targets) { width, height -> Surface? in
            attempts += 1
            guard attempts != 4 else { return nil }
            let surface = Surface(width, height)
            if attempts == 3 { partial = surface }
            return surface
        }
        XCTAssertNil(buffers.grow())
        let initial = buffers.resize(pixelWidth: 12, pixelHeight: 8)
        XCTAssertEqual(initial.map(\.0), [0, 1])
        let shown = try XCTUnwrap(initial.last?.1)
        for width in [0, -1, 12, Int.max] {
            XCTAssertTrue(buffers.resize(pixelWidth: width, pixelHeight: 8).isEmpty)
        }
        XCTAssertEqual(attempts, 2)
        XCTAssertTrue(buffers.submit(1, readback: false, synchronize: { _ in true }, process: { _ in }, completion: buffers.shownFrame))
        XCTAssertTrue(buffers.resize(pixelWidth: 14, pixelHeight: 8).isEmpty)
        XCTAssertNil(partial)
        targets.failAt = targets.made + 1
        XCTAssertNil(buffers.grow())
        XCTAssertEqual(buffers.pixelWidth, 12)
        XCTAssertEqual(buffers.count, 2)
        XCTAssertFalse(buffers.pending)
        let kept = try XCTUnwrap(buffers.trimToShown())
        XCTAssertEqual(kept.0, 0)
        XCTAssertTrue(kept.1 === shown)
        XCTAssertNil(buffers.free { _ in false })
        for index in 1 ..< WidgetRenderLimits.slots { XCTAssertEqual(buffers.grow()?.0, index) }
        let previous = attempts
        XCTAssertNil(buffers.grow())
        XCTAssertEqual(attempts, previous)
    }

    func testDelayedFrameKeepsOnlyItsBudgetUntilCompletion() throws {
        let targets = Targets()
        let buffers = WidgetFrameBuffers(targets: targets, makeSurface: Surface.init)
        let width = 4096, height = 16384
        weak let held = buffers.resize(pixelWidth: width, pixelHeight: height).first?.1
        XCTAssertNotNil(held)
        XCTAssertNil(RetainedWidgetSurface(Surface(1, 1)))
        targets.deferFrame = true
        let done = expectation(description: "Delivered on main")
        XCTAssertTrue(buffers.submit(0, readback: true, synchronize: { _ in false }, process: {
            XCTAssertTrue($0 === held)
        }, completion: { number in
            XCTAssertEqual(number, 1)
            XCTAssertNotNil(held)
            done.fulfill()
        }))
        XCTAssertTrue(targets.readback)
        buffers.release()
        XCTAssertEqual(buffers.pixelHeight, 0)
        XCTAssertEqual(buffers.count, 0)
        let other = try XCTUnwrap(RetainedWidgetSurface(Surface(width, height)))
        withExtendedLifetime(other) {
            XCTAssertNil(RetainedWidgetSurface(Surface(1, 1)))
            targets.finish()
            wait(for: [done], timeout: 2)
            XCTAssertNil(held)
            XCTAssertNotNil(RetainedWidgetSurface(Surface(1, 1)))
        }
    }

    func testBusyAndUnfinishedFramesStayUnavailableAcrossAcknowledgements() throws {
        let targets = Targets()
        let buffers = WidgetFrameBuffers(targets: targets, makeSurface: Surface.init)
        let first = try XCTUnwrap(buffers.resize(pixelWidth: 20, pixelHeight: 8).first?.1.surface as? Surface)
        first.busy = true
        XCTAssertEqual(buffers.free { ($0.surface as? Surface)?.busy == true }, 1)
        first.busy = false
        targets.deferFrame = true
        let done = expectation(description: "Older frame")
        XCTAssertTrue(buffers.submit(0, readback: false, synchronize: { _ in false }, process: { _ in }, completion: { _ in done.fulfill() }))
        targets.deferFrame = false
        XCTAssertTrue(buffers.submit(1, readback: false, synchronize: { _ in true }, process: { _ in }, completion: buffers.shownFrame))
        XCTAssertNil(buffers.free { _ in false })
        targets.finish()
        wait(for: [done], timeout: 2)
        XCTAssertEqual(buffers.free { _ in false }, 0)
        XCTAssertEqual(buffers.resize(pixelWidth: 21, pixelHeight: 9).count, 2)
        buffers.shownFrame(2)
        XCTAssertNil(buffers.trimToShown())
        XCTAssertEqual(buffers.decide(changed: false, available: 0), .draw(0))
        XCTAssertTrue(buffers.submit(0, readback: false, synchronize: { _ in true }, process: { _ in }, completion: { XCTAssertEqual($0, 3) }))
    }

    func testClearAndFenceFailuresLeaveRedrawPending() {
        let targets = Targets()
        let buffers = WidgetFrameBuffers(targets: targets, makeSurface: Surface.init)
        _ = buffers.resize(pixelWidth: 8, pixelHeight: 8)
        XCTAssertTrue(buffers.clear(0) { _ in XCTFail(); return false })
        targets.cleared = false
        XCTAssertFalse(buffers.clear(0) { _ in false })
        XCTAssertTrue(buffers.clear(0) { _ in true })
        XCTAssertFalse(buffers.submit(0, readback: false, synchronize: { _ in false }, process: { _ in XCTFail() }, completion: { _ in XCTFail() }))
        XCTAssertTrue(buffers.pending)
        XCTAssertEqual(buffers.rendered, 0)
        XCTAssertEqual(buffers.free { _ in false }, 0)
    }
}
