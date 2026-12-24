import Colors; import AppKit
import LoomUI
import LoomAppKit
import PlatformMac
import XCTest
@testable import SceneEffects

func dissolveWindow(size: CGSize = CGSize(width: 16, height: 16), style: NSWindow.StyleMask = .borderless) throws -> (NSWindow, NSView) {
    _ = NSApplication.shared
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: true)
    let view = try XCTUnwrap(window.contentView)
    view.wantsLayer = true
    return (window, view)
}

func dissolveImage(_ width: Int, _ height: Int, title: Int = 0) throws -> CGImage {
    let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(PlatformColor(0xff0000).cgColor)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(PlatformColor(0x0000ff).cgColor)
    context.fill(CGRect(x: 0, y: height - title, width: width, height: title))
    return try XCTUnwrap(context.makeImage())
}

final class ThemeDissolveTests: XCTestCase {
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

    func testChatStyleSelectsTheSweepDirectionInEitherPalette() throws {
        let (window, view) = try dissolveWindow(), image = try dissolveImage(16, 16)
        for dark in [false, true] {
            for bubbled: Bool? in [true, false, nil] {
                let run = try XCTUnwrap(ThemeDissolveRun(window: window, contentView: view, image: image, intoDark: dark, bubbled: bubbled, radial: false))
                XCTAssertEqual(run.host.value(of: "mirrored"), .bool(bubbled ?? !dark))
            }
        }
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

    func testTheOverlayHoldsTheSnapshotOverTheWindowThroughAStallUntilTheEffectShowsThenDissolvesAndLeaves() throws {
        let (window, view) = try dissolveWindow(size: CGSize(width: 64, height: 48))
        defer { ThemeDissolve.cancel(in: window) }
        window.orderFront(nil)
        let image = try dissolveImage(Int(64 * window.backingScaleFactor), Int(48 * window.backingScaleFactor))
        let run = try XCTUnwrap(ThemeDissolveRun(window: window, contentView: view, image: image, intoDark: true, bubbled: nil, radial: false))
        run.attach(to: view, in: window)
        XCTAssertTrue(run.host.layer.superlayer === view.layer)
        XCTAssertEqual(run.host.layer.frame, view.bounds)
        XCTAssertGreaterThanOrEqual(run.host.layer.zPosition, 10_000)
        XCTAssertEqual(run.host.value(of: "covered"), .bool(true))
        XCTAssertNotNil(run.host.element(id: "effect"))
        XCTAssertNotNil(run.host.element(id: "still"))
        run.reveal()
        Thread.sleep(forTimeInterval: ThemeDissolveRun.longestWait + 0.2)
        let shown = Date(timeIntervalSinceNow: ThemeDissolveRun.longestWait)
        while run.host.value(of: "covered") == .bool(true), Date() < shown { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        XCTAssertEqual(run.host.value(of: "covered"), .bool(false))
        XCTAssertEqual(run.host.value(of: "fading"), .bool(false))
        let deadline = Date(timeIntervalSinceNow: 3)
        while run.host.layer.superlayer != nil, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        XCTAssertNil(run.host.layer.superlayer)
        XCTAssertFalse(ThemeDissolve.cancel(in: window))
    }

    func testOverlaysOfRapidTogglesLeaveAndReduceMotionEndsTheRun() throws {
        let (window, view) = try dissolveWindow(), image = try dissolveImage(16, 16)
        defer { ThemeDissolve.cancel(in: window) }
        func attach(_ bubbled: Bool) throws -> ThemeDissolveRun {
            let run = try XCTUnwrap(ThemeDissolveRun(window: window, contentView: view, image: image, intoDark: false, bubbled: bubbled, radial: false))
            run.attach(to: view, in: window)
            return run
        }
        for bubbled in [true, false, true, false] {
            let run = try attach(bubbled)
            XCTAssertEqual(view.layer?.sublayers, [run.host.layer])
            XCTAssertTrue(ThemeDissolve.cancel(in: window))
            XCTAssertTrue(view.layer?.sublayers?.isEmpty ?? true)
        }
        let interrupted = try attach(false)
        interrupted.displayOptionsChanged(reduceMotion: false)
        XCTAssertTrue(interrupted.host.layer.superlayer === view.layer)
        interrupted.displayOptionsChanged(reduceMotion: true)
        XCTAssertNil(interrupted.host.layer.superlayer)
        XCTAssertFalse(ThemeDissolve.cancel(in: window))
    }
}
