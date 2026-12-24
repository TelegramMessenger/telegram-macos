import XCTest
import PlatformServices
import BoundedMemory
import WidgetRenderCore
import WidgetRenderNative
import IOSurface
@testable import WidgetRenderXPC
@testable import WidgetRenderServer

final class WidgetColorMatrixTests: XCTestCase {
    private func surface(width: Int, height: Int, bgra: [UInt8]) -> IOSurface {
        precondition(bgra.count == 4)
        let surface = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA])!
        surface.lock(options: [], seed: nil)
        let row = Data((0 ..< width).flatMap { _ in bgra })
        for line in 0 ..< height {
            precondition(SurfaceBytes.write(row, to: surface, at: line * surface.bytesPerRow))
        }
        surface.unlock(options: [], seed: nil)
        return surface
    }

    private func pixel(_ surface: IOSurface) -> [UInt8] {
        surface.lock(options: .readOnly, seed: nil)
        defer { surface.unlock(options: .readOnly, seed: nil) }
        return SurfaceBytes.copy(surface, offset: 0, count: 4).map(Array.init) ?? []
    }

    func testMonochromeMatrixGraysTheSurfaceAndKeepsAlpha() throws {
        let luma = [0.299, 0.587, 0.114]
        let matrix = (0 ..< 3).flatMap { _ in luma }
        let red = surface(width: 8, height: 4, bgra: [0, 0, 255, 255])
        try XCTUnwrap(WidgetColorMatrix(matrix)).apply(to: XCTUnwrap(WidgetSurfaceAllocation(red)))
        let result = pixel(red)
        XCTAssertEqual(result[0], result[1])
        XCTAssertEqual(result[1], result[2])
        XCTAssertEqual(Int(result[2]), 76, accuracy: 1)
        XCTAssertEqual(result[3], 255)
    }

    func testFrameKeepsItsChannelOrderWhenTheMatrixChanges() throws {
        let color = surface(width: 3, height: 3, bgra: [10, 40, 90, 128])
        let allocation = try XCTUnwrap(WidgetSurfaceAllocation(color))
        var matrix = WidgetColorMatrix([0, 1, 0, 0, 0, 1, 1, 0, 0])
        let frame = try XCTUnwrap(matrix)
        matrix = WidgetColorMatrix([0, 0, 1, 1, 0, 0, 0, 1, 0])
        frame.apply(to: allocation)
        XCTAssertEqual(pixel(color), [90, 10, 40, 128])
        try XCTUnwrap(matrix).apply(to: allocation)
        XCTAssertEqual(pixel(color), [10, 40, 90, 128])
    }

    func testInvalidMatrixLeavesPixelsAlone() throws {
        let color = surface(width: 3, height: 3, bgra: [10, 120, 230, 255])
        let allocation = try XCTUnwrap(WidgetSurfaceAllocation(color))
        for count in [0, 8, 9, 10] {
            WidgetColorMatrix(Array(repeating: .infinity, count: count))?.apply(to: allocation)
            XCTAssertEqual(pixel(color), [10, 120, 230, 255])
        }
    }

    func testIdentityLeavesPixelsAlone() throws {
        let identity: [Double] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
        let color = surface(width: 3, height: 3, bgra: [10, 120, 230, 255])
        try XCTUnwrap(WidgetColorMatrix(identity)).apply(to: XCTUnwrap(WidgetSurfaceAllocation(color)))
        XCTAssertEqual(pixel(color), [10, 120, 230, 255])
    }

    func testNativeColorMatrixRejectsInvalidInputsWithoutTouchingPixels() throws {
        let color = surface(width: 3, height: 3, bgra: [10, 120, 230, 255])
        var identity = [Int16](repeating: 0, count: 16)
        for index in [0, 5, 10, 15] { identity[index] = 1024 }
        let black = [Int16](repeating: 0, count: 16)
        let short = [Int16](repeating: 0, count: 15)
        let long = [Int16](repeating: 0, count: 17)
        let narrow = try XCTUnwrap(IOSurface(properties: [.width: 4, .height: 4, .bytesPerElement: 2, .bytesPerRow: 64]))
        XCTAssertEqual(color.lock(options: [], seed: nil), KERN_SUCCESS)
        XCTAssertFalse(WRSurfaceApplyColorMatrix(color, short, short.count, 1024))
        XCTAssertFalse(WRSurfaceApplyColorMatrix(color, long, long.count, 1024))
        XCTAssertFalse(WRSurfaceApplyColorMatrix(color, black, black.count, 0))
        XCTAssertFalse(WRSurfaceApplyColorMatrix(color, [], 0, 1024))
        XCTAssertFalse(WRSurfaceApplyColorMatrix(narrow, black, black.count, 1024))
        XCTAssertTrue(WRSurfaceApplyColorMatrix(color, identity, identity.count, 1024))
        color.unlock(options: [], seed: nil)
        XCTAssertEqual(pixel(color), [10, 120, 230, 255])
    }

    func testSettingsWithoutAMatrixStillDecode() throws {
        let old = #"{"selectsTextByDefault":true,"preparesOffscreen":false,"keepsTilesWhileHidden":false,"prefersBottomResize":false,"frameRate":60,"hostsSurfaces":false}"#
        let decoded = try JSONDecoder().decode(WidgetRenderSettings.self, from: Data(old.utf8))
        XCTAssertNil(decoded.colorMatrix)
        var settings = WidgetRenderSettings()
        settings.colorMatrix = [0.299, 0.587, 0.114, 0.299, 0.587, 0.114, 0.299, 0.587, 0.114]
        let roundTrip = WidgetRenderXPCInterface.decode(WidgetRenderSettings.self, from: WidgetRenderXPCInterface.encode(settings))
        XCTAssertEqual(roundTrip?.colorMatrix, settings.colorMatrix)
    }
}

final class WidgetFrameRingTests: XCTestCase {
    private final class Targets: PlatformLayerTargets, PlatformLayerTarget, PlatformLayerRenderer {
        var placeholder = true
        var rejectAt: Int?
        var made = 0
        var attached = 0
        var readback = false
        var deferred = false
        var callback: (() -> Void)?
        var draw: (() -> Void)?
        var renderers = 0

        func makeTarget(surface: AnyObject) -> PlatformLayerTarget? {
            made += 1
            return made == rejectAt ? nil : self
        }

        func makePlaceholder() -> PlatformLayerTarget? { placeholder ? self : nil }
        func makeRenderer(root: AnyObject) -> PlatformLayerRenderer { renderers += 1; return self }
        func clear() -> Bool { false }
        func enqueueCompletion(readback: Bool, _ completion: @escaping () -> Void) -> Bool {
            self.readback = readback
            if deferred { callback = completion }
            return deferred
        }

        var nextFrameTime: TimeInterval { .infinity }
        func target(_ target: PlatformLayerTarget) { attached += 1 }
        func place(_ root: AnyObject, in bounds: CGRect) -> Bool { false }
        func begin() -> Bool { true }
        func end(drawing bounds: CGRect?) { if bounds != nil { draw?() } }
    }

    func testCPUFallbackClearsOnlyTheFreeSurface() throws {
        let targets = Targets()
        let ring = try XCTUnwrap(WidgetFrameRing(targets: targets))
        let made = ring.resize(pixelWidth: 32, pixelHeight: 8)
        XCTAssertEqual(made.count, 2)
        let first = try XCTUnwrap(made.first?.1.surface as? IOSurface)
        let second = try XCTUnwrap(made.last?.1.surface as? IOSurface)
        XCTAssertNotNil(IOSurfaceCopyValue(first, kIOSurfaceColorSpace))
        XCTAssertEqual(first.lock(options: [], seed: nil), KERN_SUCCESS)
        XCTAssertTrue(SurfaceBytes.write(Data([1, 2, 3, 4]), to: first, at: 0))
        XCTAssertEqual(first.unlock(options: [], seed: nil), KERN_SUCCESS)
        first.incrementUseCount()
        defer { first.decrementUseCount() }
        XCTAssertEqual(second.lock(options: [], seed: nil), KERN_SUCCESS)
        XCTAssertTrue(SurfaceBytes.write(Data(repeating: 255, count: second.allocationSize), to: second, at: 0))
        XCTAssertEqual(second.unlock(options: [], seed: nil), KERN_SUCCESS)
        var delivered: [Int] = []
        XCTAssertEqual(ring.render(root: targets) { delivered.append($0.slot) }, .rendered)
        XCTAssertEqual(delivered, [1])
        XCTAssertFalse(targets.readback)
        XCTAssertEqual(first.lock(options: .readOnly, seed: nil), KERN_SUCCESS)
        XCTAssertEqual(SurfaceBytes.copy(first, offset: 0, count: 4), Data([1, 2, 3, 4]))
        XCTAssertEqual(first.unlock(options: .readOnly, seed: nil), KERN_SUCCESS)
        XCTAssertEqual(second.lock(options: .readOnly, seed: nil), KERN_SUCCESS)
        XCTAssertEqual(SurfaceBytes.copy(second, offset: 0, count: second.allocationSize), Data(count: second.allocationSize))
        XCTAssertEqual(second.unlock(options: .readOnly, seed: nil), KERN_SUCCESS)
        ring.shownFrame(1)
        XCTAssertEqual(ring.render(root: targets) { _ in XCTFail() }, .blocked)
        targets.rejectAt = targets.made + 2
        XCTAssertTrue(ring.resize(pixelWidth: 64, pixelHeight: 8).isEmpty)
        let previous = targets.attached
        XCTAssertTrue(ring.trimToShown()?.1.surface === second)
        XCTAssertEqual(targets.attached, previous + 1)
        XCTAssertEqual(ring.count, 1)
        XCTAssertTrue(ring.pending)
    }

    func testDelayedReadbackUsesSubmittedMatrixAndAllocationAfterResize() throws {
        let targets = Targets()
        targets.deferred = true
        targets.placeholder = false
        let ring = try XCTUnwrap(WidgetFrameRing(targets: targets))
        weak let held = ring.resize(pixelWidth: 8, pixelHeight: 4).first?.1
        targets.draw = {
            guard let surface = held?.surface as? IOSurface else { return XCTFail() }
            XCTAssertEqual(surface.lock(options: [], seed: nil), KERN_SUCCESS)
            XCTAssertTrue(SurfaceBytes.write(Data([10, 40, 90, 128]), to: surface, at: 0))
            XCTAssertEqual(surface.unlock(options: [], seed: nil), KERN_SUCCESS)
        }
        ring.colorMatrix = WidgetColorMatrix([0, 1, 0, 0, 0, 1, 1, 0, 0])
        let done = expectation(description: "Original frame")
        var delivered: [Int] = []
        XCTAssertEqual(ring.render(root: targets) { frame in
            delivered.append(frame.number)
            guard let surface = held?.surface as? IOSurface else { return XCTFail() }
            XCTAssertEqual(surface.lock(options: .readOnly, seed: nil), KERN_SUCCESS)
            XCTAssertEqual(SurfaceBytes.copy(surface, offset: 0, count: 4), Data([90, 10, 40, 128]))
            XCTAssertEqual(surface.unlock(options: .readOnly, seed: nil), KERN_SUCCESS)
            done.fulfill()
        }, .rendered)
        XCTAssertTrue(targets.readback)
        XCTAssertTrue(delivered.isEmpty)
        ring.colorMatrix = nil
        targets.draw = nil
        XCTAssertEqual(ring.resize(pixelWidth: 16, pixelHeight: 4).count, 2)
        XCTAssertNotNil(held)
        targets.callback?()
        targets.callback = nil
        wait(for: [done], timeout: 2)
        XCTAssertNil(held)
        ring.shownFrame(1)
        XCTAssertNil(ring.trimToShown())
        ring.release()
        XCTAssertTrue(ring.isEmpty)
        targets.deferred = false
        _ = ring.resize(pixelWidth: 8, pixelHeight: 4)
        XCTAssertEqual(ring.render(root: targets) { delivered.append($0.number) }, .rendered)
        XCTAssertEqual(delivered, [1, 2])
        XCTAssertEqual(targets.renderers, 2)
    }
}
