import AppKit
import LoomCore
import LoomUI
import XCTest
import LoomTelegram
import LoomCompiler

final class GallerySponsoredButtonTests: XCTestCase {
    func testSponsoredButtonInvokesOnPrimaryMouseDownOnce() throws {
        _ = NSApplication.shared
        let packages = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let asset = packages.appendingPathComponent("GalleryUI/Sources/GalleryUI/Loom/gallery.sponsored-button.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: asset, profile: .telegram))
        let rect = CGRect(x: 0, y: 0, width: 300, height: 40)
        var theme = LoomTheme.dark
        theme.colors["sponsoredButtonFill"] = LoomTheme.rgb(0x213040)
        let view = LoomView(document: document, context: LoomUIContext(theme: theme, localize: { $0 }),
                            initialState: ["content": .record([
                                "title": .string("Visit Channel"), "spans": .list([]), "width": .int(0), "height": .int(0),
                            ])], frame: rect, trust: .app)
        view.acceptsFocus = false
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = view
        view.updateNow()
        defer { window.orderOut(nil) }

        let button = try XCTUnwrap(view.element(id: "sponsoredButton"))
        XCTAssertEqual(view.rect(of: button), rect)
        let layer = try XCTUnwrap(button.renderObject as? CALayer)
        XCTAssertEqual(layer.cornerRadius, 10)
        XCTAssertTrue(layer.masksToBounds)
        if #available(macOS 10.15, *) {
            XCTAssertEqual(layer.cornerCurve, .continuous)
        }
        XCTAssertEqual(button.style.pressScale, 1.03, accuracy: 0.0001)
        XCTAssertEqual(button.style.accessibilityLabel, "Visit Channel")

        let point = view.convert(CGPoint(x: 12, y: 20), to: nil)
        func mouse(_ type: NSEvent.EventType, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }

        var actions: [String] = []
        view.onEmit = { name, _ in actions.append(name) }
        view.mouseDown(with: try mouse(.leftMouseDown, flags: [.control]))
        view.mouseUp(with: try mouse(.leftMouseUp, flags: [.control]))
        XCTAssertTrue(actions.isEmpty)

        view.mouseDown(with: try mouse(.leftMouseDown))
        XCTAssertEqual(actions, ["activate"])
        let press = try XCTUnwrap(layer.animation(forKey: "loom.pressScale") as? CASpringAnimation)
        XCTAssertEqual(press.mass, 5)
        XCTAssertEqual(press.stiffness, 900)
        XCTAssertEqual(press.damping, 88)
        XCTAssertEqual(press.duration / Double(press.speed), 0.3, accuracy: 0.0001)
        view.mouseUp(with: try mouse(.leftMouseUp))
        XCTAssertEqual(actions, ["activate"])
    }
}
