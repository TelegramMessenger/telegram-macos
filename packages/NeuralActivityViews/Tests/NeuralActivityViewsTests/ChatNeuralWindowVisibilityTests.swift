import LoomApp; import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import NeuralActivityViews

final class ChatNeuralWindowVisibilityTests: XCTestCase {
    private final class FakeWindow {}

    private var previous: PlatformServicing!
    private var windows: HeadlessWindows!
    private let first = FakeWindow(), second = FakeWindow()

    override func setUp() {
        super.setUp()
        previous = Platform.current
        windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        for window in [first, second] {
            windows.update(window) { $0 = PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true) }
        }
    }

    override func tearDown() {
        Platform.install(previous)
        super.tearDown()
    }

    func testAnimationFollowsOcclusionAndIgnoresFocus() {
        let surface = ChatNeuralActivitySurface()
        XCTAssertFalse(surface.isAnimating)
        surface.setPlaying(true, in: first)
        XCTAssertTrue(surface.isAnimating)

        var trace: [Bool] = []
        func step(_ change: (inout PlatformWindowState) -> Void) {
            windows.update(first, change)
            trace.append(surface.isAnimating)
        }
        step { $0.isKey = false }
        step { $0.isMinimized = true; $0.isVisible = false }
        step { $0.isMinimized = false }
        step { $0.isVisible = true }
        XCTAssertEqual(trace, [true, false, false, true])

        surface.setPlaying(false, in: first)
        XCTAssertFalse(surface.isAnimating)
        step { $0.isVisible = false }
        step { $0.isVisible = true }
        XCTAssertEqual(trace.suffix(2), [false, false])
    }

    func testRebindingAndDetachingIgnoreTheOldWindow() {
        let surface = ChatNeuralActivitySurface()
        surface.setPlaying(true, in: first)
        surface.setPlaying(true, in: first)
        XCTAssertEqual(windows.observationCount, 1)

        surface.setPlaying(true, in: second)
        XCTAssertEqual(windows.observationCount(of: first), 0)
        XCTAssertEqual(windows.observationCount(of: second), 1)
        windows.update(first) { $0.isVisible = false }
        XCTAssertTrue(surface.isAnimating)
        windows.update(second) { $0.isVisible = false }
        XCTAssertFalse(surface.isAnimating)
        windows.update(first) { $0.isVisible = true }
        XCTAssertFalse(surface.isAnimating)

        surface.setPlaying(true, in: nil)
        surface.setPlaying(true, in: nil)
        windows.update(second) { $0.isVisible = true }
        XCTAssertFalse(surface.isAnimating)
        XCTAssertEqual(windows.observationCount, 0)
    }

    func testPlayingWithoutAWindowNeedsNoObservation() {
        let surface = ChatNeuralActivitySurface()
        surface.setPlaying(true, in: first)
        surface.setPlaying(true)
        XCTAssertEqual(windows.observationCount, 0)
        windows.update(first) { $0.isVisible = false }
        XCTAssertTrue(surface.isAnimating)
        surface.setPlaying(false)
        XCTAssertFalse(surface.isAnimating)
    }

    func testClosingAndReleasingLeaveNoObservation() {
        var surface: ChatNeuralActivitySurface? = ChatNeuralActivitySurface()
        surface?.setPlaying(true, in: first)
        windows.close(first)
        XCTAssertEqual(surface?.isAnimating, false)
        surface = nil
        XCTAssertEqual(windows.observationCount, 0)
    }
}

final class ChatNeuralRenderingTests: XCTestCase {
    #if canImport(CoreGraphics)
    func testWideGamutTintKeepsDisplayAndFlareColorsSeparate() throws {
        let space = try XCTUnwrap(PlatformColorSpace.displayP3.cgColorSpace)
        let color = PlatformColor(space: .displayP3, components: [0.5, 0.25, 0.125, 0.5])
        let tint = ChatNeuralTint(color.cgColor, space: space)
        XCTAssertEqual(tint.space, space)
        XCTAssertEqual(tint.components, SIMD4(0.5, 0.25, 0.125, 0.5))
        XCTAssertNotEqual(tint.components, tint.srgb)
        XCTAssertEqual(tint.srgb.w, 0.5)
    }
    #endif

    func testMaskUsesScaledGlyphBoundsAndAlpha() throws {
        let space = LoomRasterSpace.sRGB
        var drawing = LoomPictureDrawing(size: CGSize(width: 1, height: 1))
        drawing.fill(drawing.bounds, .loomSRGB(red: 0, green: 0, blue: 0, alpha: 128 / 255))
        let image = try XCTUnwrap(drawing.image())
        let pixels = try XCTUnwrap(ChatNeuralBitmap.pixels(of: image, space: space))
        let mark = try XCTUnwrap(ChatNeuralBitmap.image(pixels, space: space))
        let mask = try XCTUnwrap(ChatNeuralBitmap.mask(mark, rect: CGRect(x: 1, y: 0, width: 1, height: 1), pixelSize: CGSize(width: 6, height: 6), scale: 2))
        XCTAssertEqual(mask.sample(2.5, 0.5), 128 / 255)
        XCTAssertEqual(mask.sample(0.5, 0.5), 0)
        XCTAssertEqual(mask.sample(2.5, 4.5), 0)
    }

    private func mark() throws -> LoomPixelImage {
        let drawing = LoomPictureDrawing(size: CGSize(width: 3, height: 2))
        return try XCTUnwrap(drawing.image { bytes, _, _, row in
            bytes[2] = 255
            bytes[3] = 255
            bytes[row + 8] = 64
            bytes[row + 11] = 64
        })
    }

    func testMosaicReadsPremultipliedRedAndBlueOnDifferentRows() throws {
        let pixels = try XCTUnwrap(ChatNeuralBitmap.pixels(of: mark(), space: LoomRasterSpace.sRGB))
        XCTAssertEqual(pixels.bytes, [255, 0, 0, 255] + Array(repeating: 0, count: 16) + [0, 0, 64, 64])
    }

    func testMorphKeepsTheTopRowAndClipsTheMark() throws {
        let image = try mark()
        let rect = CGRect(x: -1, y: 1, width: 3, height: 2)
        let size = CGSize(width: 5, height: 4)
        let mask = try XCTUnwrap(ChatNeuralBitmap.mask(image, rect: rect, pixelSize: size, scale: 1))
        XCTAssertEqual(mask.sample(0.5, 1.5), 0)
        XCTAssertEqual(mask.sample(1.5, 2.5), 64 / 255)
        XCTAssertEqual(mask.sample(1.5, 1.5), 0)
        XCTAssertNil(ChatNeuralBitmap.mask(image, rect: rect, pixelSize: size, scale: 0))
        XCTAssertNil(ChatNeuralBitmap.mask(image, rect: rect, pixelSize: CGSize(width: CGFloat.infinity, height: 4), scale: 1))
    }

    func testActivityPublishesTheCurrentCropAndScaleOnResize() throws {
        let surface = ChatNeuralActivitySurface()
        var delivered: ChatNeuralSurface.Frame?
        surface.onFrame = { delivered = $0 }
        let color = LoomColor.loomSRGB(red: 0.25, green: 0.5, blue: 1, alpha: 1)
        for size in [CGSize(width: 32, height: 20), CGSize(width: 24, height: 32)] {
            surface.update(size: size, scale: 2, tint: color, space: LoomRasterSpace.sRGB)
            delivered = nil
            surface.flush()
            let frame = try XCTUnwrap(delivered)
            XCTAssertEqual(frame.rect, CGRect(origin: .zero, size: size))
            XCTAssertEqual(frame.scale, 2)
            XCTAssertEqual(frame.image.pointSize(scale: frame.scale), size)
            XCTAssertTrue(surface.frame?.image === frame.image)
            #if canImport(CoreGraphics)
            XCTAssertTrue(surface.canvas.contents as AnyObject? === frame.image)
            XCTAssertEqual(surface.canvas.frame, frame.rect)
            #endif
        }
    }

    func testMosaicDeliversAFrameFromTheRenderingQueue() throws {
        let surface = ChatNeuralMosaicSurface(image: try mark())
        let rendered = expectation(description: "Mosaic image delivered")
        let size = CGSize(width: 40, height: 36)
        surface.update(size: size, scale: 1.5, space: LoomRasterSpace.sRGB)
        #if canImport(CoreGraphics)
        XCTAssertEqual(surface.canvas.frame, CGRect(origin: .zero, size: size))
        #endif
        surface.onFrame = { [weak surface] frame in
            guard let frame else { return }
            surface?.onFrame = nil
            XCTAssertEqual(frame.rect, CGRect(origin: .zero, size: size))
            XCTAssertEqual(frame.scale, 1.5)
            XCTAssertEqual(frame.image.pointSize(scale: frame.scale), size)
            rendered.fulfill()
        }
        surface.setPlaying(true)
        defer { surface.setPlaying(false) }
        wait(for: [rendered], timeout: 3)
    }
}
