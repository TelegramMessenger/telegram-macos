import AppKit
import LoomAppKit
import XCTest
import PlatformServices

final class DetachedWindowControlsTests: XCTestCase {
    private final class Palette: PlatformSurfacePalette {
        let background = PlatformColor(NSColor.white), lightBackground = PlatformColor(NSColor.white), darkBackground = PlatformColor(NSColor.black)
        let appearance = PlatformAppearance.light, isDark = false, usesPlainMaterial = true
    }

    private final class RecordingWindow: Window {
        var drags = 0
        override func performDrag(with event: NSEvent) { drags += 1 }
    }

    func testPressingTheCapsuleDragsTheWindowAndTheContentDoesNot() throws {
        _ = NSApplication.shared
        let rect = NSRect(x: 100, y: 100, width: 800, height: 600)
        let window = RecordingWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = View(frame: NSRect(origin: .zero, size: rect.size)); window.minSize = rect.size
        defer { window.close() }
        XCTAssertGreaterThan(DetachedWindowControls.install(on: window, palette: Palette()).reservedWidth, 0)
        window.setFrame(rect, display: false)
        let content = try XCTUnwrap(window.contentView), frame = try XCTUnwrap(content.superview)
        frame.setFrameSize(window.minSize); frame.layoutSubtreeIfNeeded(); content.frame = frame.bounds
        func glass(in view: NSView) -> NSView? { view is PlatformGlassGroup ? view : view.subviews.lazy.compactMap(glass).first }
        let capsule = try XCTUnwrap(glass(in: content))
        let insideContent = content.convert(NSPoint(x: content.bounds.midX, y: content.bounds.midY), to: nil)
        let insideCapsule = capsule.convert(NSPoint(x: 5, y: capsule.bounds.midY), to: nil)
        func mouseDown(_ p: NSPoint) -> NSEvent { NSEvent.mouseEvent(with: .leftMouseDown, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        XCTAssertTrue(frame.bounds.contains(insideCapsule))
        window.sendEvent(mouseDown(insideContent)); XCTAssertEqual(window.drags, 0)
        window.sendEvent(mouseDown(insideCapsule)); XCTAssertEqual(window.drags, 1)
    }
}
