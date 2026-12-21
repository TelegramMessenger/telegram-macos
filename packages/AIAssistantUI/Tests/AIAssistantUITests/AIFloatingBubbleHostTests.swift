import XCTest
import AppKit
import LoomAppKit; import FoundationUtils; import Colors
import LoomUI
import InputDataUI
import ColorPalette
import TelegramTheme
@testable import AIAssistantUI

final class AIFloatingBubbleHostTests: XCTestCase {
    private func makeBubble() throws -> (AIFloatingBubbleView, LoomView, NSView) {
        AIFloatingTestTheme.installIfNeeded()
        let environment = LoomUIEnvironment(overrideTrust: .app) {
            LoomUIContext(theme: .light, localize: { $0 })
        }
        let bubble = AIFloatingBubbleView()
        bubble.install(environment: environment, account: nil, images: nil)
        let content = try XCTUnwrap(bubble.content)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 600))
        host.addSubview(content)
        bubble.frame = NSRect(x: 100, y: 200, width: 56, height: 56)
        return (bubble, content, host)
    }

    private func event(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testTheDocumentViewSitsOnTheHostAroundTheBubbleAndFloatsAboveModals() throws {
        let (bubble, content, _) = try makeBubble()
        XCTAssertTrue(bubble.isAttached)
        XCTAssertEqual(content.frame, NSRect(x: 67, y: 167, width: 122, height: 122))
        XCTAssertEqual(content.identifier?.rawValue, "floatingAboveModals")
    }

    func testHitTestingKeepsTheBubbleFrameAndPassesThroughWhileThePanelIsOpen() throws {
        let (bubble, content, host) = try makeBubble()
        XCTAssertFalse(AIFloatingBubbleView.usesDuck)
        XCTAssertTrue(host.hitTest(NSPoint(x: 128, y: 228)) === content)
        XCTAssertTrue(host.hitTest(NSPoint(x: 101, y: 201)) === content)
        XCTAssertTrue(host.hitTest(NSPoint(x: 80, y: 180)) === host)
        XCTAssertTrue(host.hitTest(NSPoint(x: 170, y: 228)) === host)
        var open = true
        bubble.passesThrough = { open }
        XCTAssertTrue(host.hitTest(NSPoint(x: 128, y: 228)) === host)
        open = false
        XCTAssertTrue(host.hitTest(NSPoint(x: 128, y: 228)) === content)
    }

    func testMouseEventsReachTheAssistantCallbacks() throws {
        let (bubble, content, _) = try makeBubble()
        var calls: [String] = []
        bubble.onPress = { _ in calls.append("press") }
        bubble.onDrag = { _ in calls.append("drag") }
        bubble.onRelease = { _ in calls.append("release") }
        bubble.onRightClick = { _ in calls.append("menu") }
        let point = NSPoint(x: 128, y: 228)
        content.mouseDown(with: event(.leftMouseDown, at: point))
        content.mouseDragged(with: event(.leftMouseDragged, at: NSPoint(x: 140, y: 240)))
        content.mouseUp(with: event(.leftMouseUp, at: NSPoint(x: 140, y: 240)))
        content.rightMouseDown(with: event(.rightMouseDown, at: point))
        XCTAssertEqual(calls, ["press", "drag", "release", "menu"])
    }

    func testDeformationKeepsTheBubbleCenterFixed() throws {
        let (bubble, content, _) = try makeBubble()
        let layer = try XCTUnwrap(content.layer)
        bubble.deform { size in
            CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2)
                .concatenating(CGAffineTransform(rotationAngle: 0.5))
                .concatenating(CGAffineTransform(scaleX: 1.3, y: 0.8))
                .concatenating(CGAffineTransform(translationX: size.width / 2, y: size.height / 2))
        }
        let transform = CATransform3DGetAffineTransform(layer.sublayerTransform)
        let anchor = CGPoint(x: layer.anchorPoint.x * content.bounds.width, y: layer.anchorPoint.y * content.bounds.height)
        let center = CGPoint(x: content.bounds.midX - anchor.x, y: content.bounds.midY - anchor.y)
        let mapped = center.applying(transform)
        XCTAssertEqual(mapped.x, center.x, accuracy: 1e-9)
        XCTAssertEqual(mapped.y, center.y, accuracy: 1e-9)
        XCTAssertEqual(bubble.pivot.x, center.x, accuracy: 1e-9)
        XCTAssertEqual(bubble.pivot.y, center.y, accuracy: 1e-9)
    }
}

enum AIFloatingTestTheme {
    static func installIfNeeded() {
        _ = NSApplication.shared
        guard !(presentation is TelegramPresentationTheme) else { return }
        let image = NSImage(size: CGSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.black.setFill()
            rect.fill()
            return true
        }
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in image },
            icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { setDefaultTheme(for: $0) },
            liteMode: { .standart },
            darkAppearance: { theme }
        ))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init()), animated: false)
    }
}
