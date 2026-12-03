import AppKit
import XCTest
@testable import DustLayer

final class ThemeDissolveTests: XCTestCase {
    func testChatStyleSelectsTheSweepDirectionInEitherPalette() throws {
        let (window, contentView, image) = try fixture()
        let style = ThemeDissolveStyle()

        for dark in [false, true] {
            XCTAssertTrue(ThemeDissolveRun(window: window, contentView: contentView, image: image, style: style, intoDark: dark, bubbled: true).mirrored)
            XCTAssertFalse(ThemeDissolveRun(window: window, contentView: contentView, image: image, style: style, intoDark: dark, bubbled: false).mirrored)
            XCTAssertEqual(ThemeDissolveRun(window: window, contentView: contentView, image: image, style: style, intoDark: dark, bubbled: nil).mirrored, !dark)
        }
    }

    func testRapidTogglesRemoveOldOverlaysAndExpireWithoutRenderedFrames() throws {
        let (window, contentView, image) = try fixture()
        defer { ThemeDissolve.cancel(in: window) }
        var style = ThemeDissolveStyle()
        style.sweep = 0.01
        style.lifeMax = 0.01

        var canceled: [ThemeDissolveRun] = []
        for bubbled in [true, false, true, false] {
            let run = ThemeDissolveRun(window: window, contentView: contentView, image: image, style: style, intoDark: false, bubbled: bubbled)
            run.attach(to: contentView, in: window)
            XCTAssertEqual(contentView.subviews, [run.view])
            XCTAssertTrue(ThemeDissolve.cancel(in: window))
            XCTAssertTrue(contentView.subviews.isEmpty)
            canceled.append(run)
        }

        style.sweep = 0.2
        let latest = ThemeDissolveRun(window: window, contentView: contentView, image: image, style: style, intoDark: false, bubbled: true)
        latest.attach(to: contentView, in: window)
        withExtendedLifetime(canceled) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            XCTAssertEqual(contentView.subviews, [latest.view])
            RunLoop.main.run(until: Date(timeIntervalSinceNow: style.duration))
        }
        XCTAssertTrue(contentView.subviews.isEmpty)
        XCTAssertNil(latest.view.layer?.superlayer)
        XCTAssertFalse(ThemeDissolve.cancel(in: window))
    }

    private func fixture() throws -> (NSWindow, NSView, CGImage) {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 16, height: 16)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        let contentView = try XCTUnwrap(window.contentView)
        contentView.wantsLayer = true
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return (window, contentView, try XCTUnwrap(context.makeImage()))
    }
}
