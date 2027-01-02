import XCTest
import AppKit
import FoundationUtils; import Colors; import PlatformServices; import LoomApp; import LoomCore
import LoomUI
import InputDataUI
import UITestSupport
@testable import AIAssistantUI

private final class ScaledWindow: NSWindow {
    var scale: CGFloat = 1
    override var backingScaleFactor: CGFloat { scale }
}

final class AIFloatingBubbleHostTests: XCTestCase {
    private func makeBubble() throws -> (AIFloatingBubbleView, any LoomPageView, NSView) {
        _ = TestTheme.systemGlassOnce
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
        bubble.deform((angle: 0.5, along: 1.3, across: 0.8))
        let transform = CATransform3DGetAffineTransform(layer.sublayerTransform)
        let anchor = CGPoint(x: layer.anchorPoint.x * content.bounds.width, y: layer.anchorPoint.y * content.bounds.height)
        let center = CGPoint(x: content.bounds.midX - anchor.x, y: content.bounds.midY - anchor.y)
        let mapped = center.applying(transform)
        XCTAssertEqual(mapped.x, center.x, accuracy: 1e-9)
        XCTAssertEqual(mapped.y, center.y, accuracy: 1e-9)
        XCTAssertEqual(bubble.pivot.x, center.x, accuracy: 1e-9)
        XCTAssertEqual(bubble.pivot.y, center.y, accuracy: 1e-9)
    }

    func testBusyCloudFollowsWindowVisibilityAndHoldsTheFinishingPortrait() throws {
        try XCTSkipUnless(LoomShaders.isAvailable && !LoomAccessibilityDisplay.reduceMotion())
        if #available(macOS 12, *) { try XCTSkipIf(ProcessInfo.processInfo.isLowPowerModeEnabled) }
        let (bubble, content, host) = try makeBubble()
        let window = ScaledWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = host
        defer { window.orderOut(nil) }
        bubble.setBusy(true)
        content.updateNow()
        let cloud = try XCTUnwrap(content.attachmentLayer(id: "cloud"))
        for shown in [true, false, true] {
            if shown { window.orderFront(nil) } else { window.orderOut(nil) }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            XCTAssertEqual(window.isVisible, shown)
            let before = LoomShaders.drawCount
            RunLoop.main.run(until: Date(timeIntervalSinceNow: shown ? 0.5 : 0.1))
            XCTAssertTrue(content.attachmentLayer(id: "cloud") === cloud)
            if shown { XCTAssertGreaterThan(LoomShaders.drawCount, before) }
            else { XCTAssertEqual(LoomShaders.drawCount, before) }
        }
        let original = try XCTUnwrap(LoomLayerSnapshot.image(of: try XCTUnwrap(content.layer), native: (1, CGColorSpaceCreateDeviceRGB())))
        bubble.setAvatar(original)
        bubble.setBusy(false)
        for avatar in [nil, try XCTUnwrap(original.cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1)))] {
            bubble.setAvatar(avatar)
            var held: LoomPixelImage?
            _ = try XCTUnwrap(content.images).loadImage("bubble.picture:2", size: CGSize(width: 40, height: 40), scale: 1) { image, _ in held = image }
            XCTAssertTrue(held === original)
        }
    }

    func testHiddenCountsAreCenteredInBothThemesAndScalesAndNeverStale() throws {
        let square = CGRect(x: 0, y: 0, width: 120, height: 120)
        let document = try LoomScreenSource.bundled(id: "ai.floating.bubble", bundle: .module).bundledDocument()
        for (theme, scale) in [(LoomTheme.light, CGFloat(1)), (.light, 2), (.dark, 1), (.dark, 2)] {
            let window = ScaledWindow(contentRect: square, styleMask: .borderless, backing: .buffered, defer: true)
            window.scale = scale
            let view = LoomPlatformView.openPage(document: document, context: .init(theme: theme, localize: { $0 }), initialState: ["chatSurface": .bool(true)], frame: square, trust: .app)
            view.backgroundToken = "clear"
            window.contentView?.wantsLayer = true
            window.contentView?.addSubview(view)
            view.viewDidChangeBackingProperties()
            var shapes: Set<[Int]> = []
            for count in [99, 0, 1, 9, 10, 99] {
                let name = "\(count) at \(scale)", size = Double(scale)
                let avatar: Value = ["id": "7", "image": "", "more": .int(count), "x": 60, "y": 75, "k": 1, "turn": 0, "o": 1]
                let soap: Value = ["o": 1, "avatars": .list([avatar]), "drops": [], "gathered": 0, "popped": false]
                XCTAssertTrue(view.handle("showSoap", [soap]))
                view.updateNow()
                let image = try XCTUnwrap(LoomLayerSnapshot.image(of: try XCTUnwrap(view.layer), native: (scale, CGColorSpaceCreateDeviceRGB())))
                let data = try XCTUnwrap(image.dataProvider?.data as Data?)
                var xs: [Double] = [], ys: [Double] = [], tint = 0
                for row in 0 ..< image.height {
                    let y = (Double(image.height - 1 - row) + 0.5) / size
                    for column in 0 ..< image.width where abs(y - 75) < 5 && abs((Double(column) + 0.5) / size - 60) < 11 {
                        let pixel = row * image.bytesPerRow + column * 4, blue = data[pixel], red = data[pixel + 2]
                        if red > 200, blue > 200 {
                            xs.append((Double(column) + 0.5) / size)
                            ys.append(y)
                        } else if red < 120, blue > 170, data[pixel + 3] > 240 {
                            tint += 1
                        }
                    }
                }
                guard count > 0 else {
                    XCTAssertEqual(tint, 0, name)
                    continue
                }
                XCTAssertGreaterThan(tint, Int(100 * scale * scale), name)
                let left = try XCTUnwrap(xs.min(), name), right = try XCTUnwrap(xs.max(), name)
                XCTAssertEqual((left + right) / 2, 60, accuracy: 1.5, name)
                XCTAssertEqual((try XCTUnwrap(ys.min(), name) + XCTUnwrap(ys.max(), name)) / 2, 75, accuracy: 1.5, name)
                shapes.insert([xs.count, Int((right - left) * size)])
            }
            XCTAssertEqual(shapes.count, 4)
        }
    }
}
