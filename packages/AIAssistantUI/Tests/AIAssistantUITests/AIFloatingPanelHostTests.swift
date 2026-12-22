import XCTest
import AppKit
import LoomCore
import LoomAppKit; import FoundationUtils; import Colors
import LoomUI
import InputDataUI
@testable import AIAssistantUI

final class AIFloatingPanelHostTests: XCTestCase {
    private let panelFrame = NSRect(x: 100, y: 80, width: 380, height: 600)

    func testEventMadeForTheCurrentFrameIsNotRebuilt() throws {
        let window = NSWindow(contentRect: NSRect(x: 300, y: 200, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 50, y: 60), modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 7, clickCount: 1, pressure: 1))
        XCTAssertTrue(AIFloatingAssistant.placed(event, in: window) === event)
        window.setFrame(NSRect(x: 100, y: 100, width: 600, height: 500), display: false)
        XCTAssertTrue(AIFloatingAssistant.placed(event, in: window) === event)
    }

    private func makePanel() throws -> (AIFloatingPanelView, NSView) {
        AIFloatingTestTheme.installIfNeeded()
        let environment = LoomUIEnvironment(overrideTrust: .app) {
            LoomUIContext(theme: .light, localize: { $0 })
        }
        let panel = try XCTUnwrap(AIFloatingPanelView(frame: panelFrame, environment: environment, account: nil))
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 900))
        host.addSubview(panel.content)
        panel.content.layoutSubtreeIfNeeded()
        return (panel, host)
    }

    func testThePanelDocumentHostsTheChatSlotClippedToTheGlassCorners() throws {
        let (panel, host) = try makePanel()
        XCTAssertTrue(panel.isAttached)
        XCTAssertTrue(panel.content.superview === host)
        XCTAssertEqual(panel.content.frame, panelFrame.insetBy(dx: -24, dy: -24))
        XCTAssertTrue(panel.sheets.superview === panel.content)
        XCTAssertEqual(panel.sheets.frame, NSRect(x: 24, y: 24, width: panelFrame.width, height: panelFrame.height))
        let layer = try XCTUnwrap(panel.sheets.layer)
        XCTAssertEqual(layer.cornerRadius, 22)
        XCTAssertTrue(layer.masksToBounds)
        if #available(macOS 10.15, *) { XCTAssertEqual(layer.cornerCurve, .continuous) }
    }

    func testTheChatFollowsThePanelFrame() throws {
        let (panel, _) = try makePanel()
        let chat = NSView(frame: .zero)
        panel.sheets.addSubview(chat, positioned: .below, relativeTo: nil)
        panel.frame = NSRect(x: 60, y: 40, width: 420, height: 640)
        panel.content.layoutSubtreeIfNeeded()
        XCTAssertEqual(panel.content.frame, NSRect(x: 36, y: 16, width: 468, height: 688))
        XCTAssertEqual(panel.sheets.frame.size, NSSize(width: 420, height: 640))
        XCTAssertEqual(chat.frame, panel.sheets.bounds)
    }

    func testHitsOutsideThePanelFrameFallThroughTheGlassMargin() throws {
        let (panel, host) = try makePanel()
        XCTAssertFalse(host.hitTest(NSPoint(x: 300, y: 300)) === panel.sheets)
        let chat = NSView(frame: panel.sheets.bounds)
        panel.sheets.addSubview(chat)
        XCTAssertTrue(host.hitTest(NSPoint(x: 90, y: 300)) === host)
        XCTAssertTrue(host.hitTest(NSPoint(x: 300, y: 70)) === host)
        XCTAssertTrue(host.hitTest(NSPoint(x: 300, y: 300)) === chat)
        XCTAssertTrue(host.hitTest(NSPoint(x: 101, y: 81)) === chat)
    }

    func testTheResizeCursorFollowsThePanelEdges() throws {
        let (panel, _) = try makePanel()
        let cursor = try XCTUnwrap(panel.content.pointerCursor)
        for size in [panelFrame.size, NSSize(width: 520, height: 700)] {
            panel.frame.size = size
            panel.content.layoutSubtreeIfNeeded()
            let slot = panel.sheets.frame
            XCTAssertEqual(cursor(CGPoint(x: slot.minX, y: slot.midY)), PlatformCursorShape.frameResize(.left).nativeCursor)
            XCTAssertEqual(cursor(CGPoint(x: slot.maxX - 1, y: slot.maxY - 1)), PlatformCursorShape.frameResize(.bottomRight).nativeCursor)
            XCTAssertNil(cursor(CGPoint(x: slot.minX - 1, y: slot.midY)))
            XCTAssertNil(cursor(CGPoint(x: slot.midX, y: slot.midY)))
        }
    }

    func testRepeatedOpenAndCloseReleasesThePanel() throws {
        weak var released: AIFloatingPanelView?
        weak var slot: NSView?
        try autoreleasepool {
            let (panel, host) = try makePanel()
            for _ in 0 ..< 3 {
                panel.content.removeFromSuperview()
                XCTAssertFalse(panel.isAttached)
                host.addSubview(panel.content)
                panel.content.layoutSubtreeIfNeeded()
                XCTAssertEqual(panel.content.subviews.filter { $0 === panel.sheets }.count, 1)
            }
            (released, slot) = (panel, panel.sheets)
        }
        XCTAssertNil(released)
        XCTAssertNil(slot)
    }

    func testTheMorphClipLandsOnTheMorphRectAndTheContentScalesAroundIt() throws {
        let (panel, _) = try makePanel()
        let layer = try XCTUnwrap(panel.content.layer)
        let final = AIFloatingMorphState(rect: panelFrame, cornerRadius: panel.cornerRadius, openness: 1)
        let collapsed = AIFloatingMorphState(rect: NSRect(x: 400, y: 600, width: 56, height: 56), cornerRadius: 28, openness: 0)
        func point(_ p: CGPoint) -> Value { [.double(Double(p.x)), .double(Double(p.y))] }
        let motion = AIFloatingAssistant.panelMotion("morph",
            .list([collapsed, final].map { .list($0.values.map(Value.double)) }), [.double(0), .double(1)],
            .double(0.4), .double(0), .list(final.values.map(Value.double)),
            [.double(Double(panel.content.bounds.width)), .double(Double(panel.content.bounds.height))],
            point(layer.anchorPoint), point(layer.position), point(.zero), .bool(false), .bool(true))
        func track(_ name: String, _ key: String) throws -> [Double] {
            guard case let .record(record)? = motion[name], case let .list(values)? = record[key] else { throw XCTSkip("no \(name).\(key)") }
            return values.compactMap(\.asDouble)
        }
        let scale = try track("panel", "scale")
        let x = try track("panel", "x"), y = try track("panel", "y")
        let width = try track("clip", "width"), height = try track("clip", "height"), radius = try track("clip", "cornerRadius")
        let center = CGPoint(x: try track("clip", "x")[0], y: try track("clip", "y")[0])
        for (index, state) in [collapsed, final].enumerated() {
            let k = CGFloat(scale[index])
            let origin = CGPoint(x: x[index], y: y[index])
            let anchor = CGPoint(x: layer.anchorPoint.x * layer.bounds.width, y: layer.anchorPoint.y * layer.bounds.height)
            func place(_ p: CGPoint) -> CGPoint { CGPoint(x: origin.x + k * (p.x - anchor.x), y: origin.y + k * (p.y - anchor.y)) }
            let low = place(CGPoint(x: center.x - CGFloat(width[index]) / 2, y: center.y - CGFloat(height[index]) / 2))
            let high = place(CGPoint(x: center.x + CGFloat(width[index]) / 2, y: center.y + CGFloat(height[index]) / 2))
            XCTAssertEqual(low.x, state.rect.minX, accuracy: 1e-9)
            XCTAssertEqual(low.y, state.rect.minY, accuracy: 1e-9)
            XCTAssertEqual(high.x, state.rect.maxX, accuracy: 1e-9)
            XCTAssertEqual(high.y, state.rect.maxY, accuracy: 1e-9)
            XCTAssertEqual(CGFloat(radius[index]) * k, state.cornerRadius, accuracy: 1e-9)
        }
        XCTAssertEqual(scale[1], 1)
        XCTAssertEqual(x[1], Double(layer.position.x))
        XCTAssertEqual(y[1], Double(layer.position.y))
    }

    func testClippingMasksTheContentWithTheContinuousPanelRect() throws {
        let (panel, _) = try makePanel()
        panel.clipping = true
        XCTAssertTrue(panel.content.layer?.mask === panel.clip)
        XCTAssertEqual(panel.clip.bounds.size, panelFrame.size)
        XCTAssertEqual(panel.clip.position, CGPoint(x: panel.content.bounds.midX, y: panel.content.bounds.midY))
        if #available(macOS 10.15, *) { XCTAssertEqual(panel.clip.cornerCurve, .continuous) }
        panel.clipping = false
        XCTAssertNil(panel.content.layer?.mask)
    }

    func testASettleTweensTheFrameLikeTheFormerAnimator() throws {
        let motion = AIFloatingAssistant.panelMotion("settle", [.double(10), .double(20), .double(300), .double(400)], [.double(40), .double(20), .double(300), .double(400)])
        let track = try XCTUnwrap(motion["settle"])
        let layer = CALayer()
        XCTAssertTrue(LoomHostedKeyframes.run(track, on: layer, key: "settle"))
        let position = try XCTUnwrap(layer.animation(forKey: "settle.position") as? CAKeyframeAnimation)
        XCTAssertEqual(position.duration, 0.2)
        XCTAssertEqual(position.values?.compactMap { ($0 as? NSValue)?.pointValue }, [NSPoint(x: 10, y: 20), NSPoint(x: 40, y: 20)])
        XCTAssertEqual(position.timingFunctions?.first?.description, CAMediaTimingFunction(name: .default).description)
        XCTAssertTrue(position.isRemovedOnCompletion)
    }
}
