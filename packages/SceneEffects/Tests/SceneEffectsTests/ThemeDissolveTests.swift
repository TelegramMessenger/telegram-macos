import Colors; import AppKit
import LoomUI
import LoomAppKit
import Metal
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
                let run = ThemeDissolveRun(window: window, contentView: view, image: image, style: .init(), intoDark: dark, bubbled: bubbled)
                XCTAssertEqual(run.mirrored, bubbled ?? !dark)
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
        let color = try XCTUnwrap(NSBitmapImageRep(cgImage: aligned.bitmap).colorAt(x: aligned.width / 2, y: aligned.height - 5)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(color.redComponent, 0.7)
        XCTAssertLessThan(color.blueComponent, 0.32)
        view.setBoundsSize(NSSize(width: view.frame.width / 1.25, height: view.frame.height / 1.25))
        XCTAssertNotNil(ThemeDissolveRun.alignedSnapshot(image, for: window))
    }

    func testTimeTravelFramesRenderDissolvingParticlesAndSweepAcrossWindow() throws {
        let renderer = try XCTUnwrap(ThemeDissolveRenderer.shared)
        let width = 320, height = 200, style = ThemeDissolveStyle()
        let size = CGSize(width: width, height: height), total = width * height
        let grid = style.grid(for: size)
        let draw = try XCTUnwrap(renderer.prepare(dissolveImage(width, height)))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let target = try XCTUnwrap(renderer.device.makeTexture(descriptor: descriptor))
        func frame(_ time: Float, mirrored: Bool = false) throws -> (opaque: Int, clear: Int, translucent: Int, swept: Int) {
            let buffer = try XCTUnwrap(renderer.queue.makeCommandBuffer())
            let uniforms = style.uniforms(size: size, block: grid.block, columns: grid.columns, rows: grid.rows, time: time, seed: 1337, mirrored: mirrored)
            XCTAssertTrue(draw.encode(buffer, target: target, uniforms: uniforms.values, instances: grid.columns * grid.rows))
            buffer.commit()
            buffer.waitUntilCompleted()
            XCTAssertEqual(buffer.status, .completed)
            var bytes = [UInt8](repeating: 0, count: total * 4)
            target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            let alpha = (0..<total).map { bytes[$0 * 4 + 3] }
            let swept = alpha.indices.filter { $0 % width > width * 3 / 4 && alpha[$0] > 15 }
            return (alpha.filter { $0 > 240 }.count, alpha.filter { $0 < 10 }.count, alpha.filter { (10...240).contains($0) }.count, swept.count)
        }
        XCTAssertGreaterThan(try frame(0).opaque, total * 95 / 100)
        let mid = try frame(0.20)
        XCTAssertGreaterThan(mid.clear, total / 5)
        XCTAssertGreaterThan(mid.opaque, total / 5)
        XCTAssertGreaterThan(mid.translucent, 100)
        XCTAssertGreaterThan(mid.swept, 50)
        XCTAssertGreaterThan(try frame(0.20, mirrored: true).translucent, 100)
        XCTAssertGreaterThan(try frame(0.98).clear, total * 95 / 100)
    }

    func testRapidTogglesRemoveOldOverlaysAndExpireWithoutRenderedFrames() throws {
        let (window, view) = try dissolveWindow(), image = try dissolveImage(16, 16)
        defer { ThemeDissolve.cancel(in: window) }
        var style = ThemeDissolveStyle()
        (style.sweep, style.lifeMax) = (0.01, 0.01)
        func attach(_ bubbled: Bool) -> ThemeDissolveRun {
            let run = ThemeDissolveRun(window: window, contentView: view, image: image, style: style, intoDark: false, bubbled: bubbled)
            run.attach(to: view, in: window)
            return run
        }
        let canceled = [true, false, true, false].map { bubbled in
            let run = attach(bubbled)
            XCTAssertEqual(view.layer?.sublayers, [run.view.surface])
            XCTAssertTrue(ThemeDissolve.cancel(in: window))
            XCTAssertTrue(view.layer?.sublayers?.isEmpty ?? true)
            return run
        }
        let interrupted = attach(false)
        interrupted.displayOptionsChanged(reduceMotion: false)
        XCTAssertTrue(interrupted.view.surface.superlayer === view.layer)
        interrupted.displayOptionsChanged(reduceMotion: true)
        XCTAssertNil(interrupted.view.surface.superlayer)
        XCTAssertFalse(ThemeDissolve.cancel(in: window))
        style.sweep = 0.2
        let child = LoomHostView(frame: view.bounds)
        child.wantsLayer = true
        child.layer?.backgroundColor = PlatformColor(0x00ff00).cgColor
        view.addSubview(child)
        let latest = attach(true)
        view.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(latest.view.surface.zPosition, child.layer?.zPosition ?? 0)
        XCTAssertGreaterThanOrEqual(latest.view.surface.zPosition, 10_000)
        withExtendedLifetime(canceled) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            XCTAssertTrue(latest.view.surface.superlayer === view.layer)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: style.duration))
        }
        XCTAssertNil(latest.view.surface.superlayer)
        XCTAssertFalse(ThemeDissolve.cancel(in: window))
    }
}
