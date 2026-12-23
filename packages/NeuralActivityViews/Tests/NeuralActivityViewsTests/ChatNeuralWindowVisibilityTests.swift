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
    func testWideGamutTintKeepsDisplayAndFlareColorsSeparate() throws {
        let space = try XCTUnwrap(PlatformColorSpace.displayP3.cgColorSpace)
        let color = PlatformColor(space: .displayP3, components: [0.5, 0.25, 0.125, 0.5])
        let tint = ChatNeuralTint(color.cgColor, space: space)
        XCTAssertEqual(tint.space, space)
        XCTAssertEqual(tint.components, SIMD4(0.5, 0.25, 0.125, 0.5))
        XCTAssertNotEqual(tint.components, tint.srgb)
        XCTAssertEqual(tint.srgb.w, 0.5)
    }

    func testMaskUsesScaledGlyphBoundsAndAlpha() throws {
        let space = try XCTUnwrap(PlatformColorSpace.sRGB.cgColorSpace)
        let image = try XCTUnwrap(PlatformImage(width: 1, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data([0, 0, 0, 128]))))
        let pixels = try XCTUnwrap(ChatNeuralBitmap.pixels(of: image, space: space))
        let mark = try XCTUnwrap(ChatNeuralBitmap.image(pixels, space: space))
        let mask = try XCTUnwrap(ChatNeuralBitmap.mask(mark, rect: CGRect(x: 1, y: 0, width: 1, height: 1), pixelSize: CGSize(width: 6, height: 6), scale: 2))
        XCTAssertEqual(mask.sample(2.5, 0.5), 128 / 255)
        XCTAssertEqual(mask.sample(0.5, 0.5), 0)
        XCTAssertEqual(mask.sample(2.5, 4.5), 0)
    }
}
