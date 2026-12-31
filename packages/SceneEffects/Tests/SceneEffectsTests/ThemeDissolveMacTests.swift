import AppKit
import LoomApp
import LoomAppKit
import PlatformMac
import XCTest
@testable import SceneEffects

final class ThemeDissolveMacTests: XCTestCase {
    func testTransitionCaptureOnlyPreparesFallbackWhenNeeded() throws {
        let (window, view) = try dissolveWindow()
        defer { window.orderOut(nil) }
        let host: MacSnapshotHost = view
        let image = try dissolveImage(16, 16)
        var prepared = 0
        let captured = host.transitionImage(capture: { source, rect in
            XCTAssertTrue(source === view)
            XCTAssertEqual(rect, view.bounds)
            return image
        }, fallback: LoomModalMorph.snapshotImage(_:), prepareFallback: { prepared += 1 })
        XCTAssertNotNil(captured)
        XCTAssertEqual(prepared, 0)
        _ = host.transitionImage(capture: { _, _ in nil }, fallback: LoomModalMorph.snapshotImage(_:),
                                 prepareFallback: { prepared += 1 })
        XCTAssertEqual(prepared, 1)
    }

    func testAlignedSnapshotCropsFilledTitlebarAndSupportsScaledContentBounds() throws {
        let (window, view) = try dissolveWindow(size: CGSize(width: 200, height: 150), style: [.titled, .closable, .resizable])
        let scale = window.backingScaleFactor, size = window.frame.size
        let title = Int(((size.height - view.frame.height) * scale).rounded())
        XCTAssertGreaterThan(title, 2)
        let image = try dissolveImage(Int(size.width * scale), Int(size.height * scale), title: title)
        let aligned = try XCTUnwrap(ThemeDissolveRun.alignedSnapshot(image, for: window))
        XCTAssertEqual(aligned.width, image.width)
        XCTAssertEqual(CGFloat(aligned.height), view.frame.height * scale, accuracy: 2)
        let color = try XCTUnwrap(NSBitmapImageRep(cgImage: aligned).colorAt(x: aligned.width / 2, y: aligned.height - 5)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(color.redComponent, 0.7)
        XCTAssertLessThan(color.blueComponent, 0.32)
        view.setBoundsSize(NSSize(width: view.frame.width / 1.25, height: view.frame.height / 1.25))
        XCTAssertNotNil(ThemeDissolveRun.alignedSnapshot(image, for: window))
    }
}
