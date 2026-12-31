import XCTest
import AppKit
import LoomCore
import FoundationUtils; import Colors; import PlatformServices
import LoomUI
import InputDataUI; import SharedCore
import UITestSupport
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
        _ = TestTheme.systemGlassOnce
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
        let final = MorphState(rect: panelFrame, cornerRadius: panel.cornerRadius, openness: 1)
        let collapsed = MorphState(rect: NSRect(x: 400, y: 600, width: 56, height: 56), cornerRadius: 28, openness: 0)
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

    func testOpenSheetsAndAnIncomingChatFollowAResize() throws {
        let (panel, host) = try makePanel()
        let chat = NSView(frame: panel.sheets.bounds), incoming = NSView(frame: panel.sheets.bounds), badge = NSView(frame: NSRect(x: 8, y: 8, width: 20, height: 20))
        [chat, incoming, badge].forEach { panel.sheets.addSubview($0) }
        let window = Window(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = host
        let pages = try (0 ..< 2).map { _ in LoomScreenModal(try LoomScreenController(.binary(Document(nodes: [Node(kind: .rect)]).encoded()), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }), size: NSSize(width: 200, height: 100)) }
        let modals = pages.map { LoomDocumentModal(content: $0, window: window, animated: false, parentView: panel.sheets) }
        modals.forEach { $0.show() }
        defer { modals.forEach { $0.close() } }
        for size in [NSSize(width: 520, height: 640), NSSize(width: 340, height: 420)] {
            panel.frame.size = size
            panel.content.layoutSubtreeIfNeeded()
            let bounds = NSRect(origin: .zero, size: size)
            for view in [chat, incoming] { XCTAssertEqual(view.frame, bounds) }
            XCTAssertEqual(badge.frame.size, NSSize(width: 20, height: 20))
            window.layoutIfNeeded()
            for page in pages.map(\.view) {
                let shown = page.convert(page.bounds, to: panel.sheets)
                XCTAssertEqual(shown.midX, bounds.midX, accuracy: 1)
                XCTAssertEqual(shown.midY, bounds.midY, accuracy: 1)
            }
            let hit = try XCTUnwrap(host.hitTest(NSPoint(x: panel.frame.midX, y: panel.frame.midY)))
            XCTAssertTrue(hit.isDescendant(of: modals[1].rootView.view))
        }
    }

    func testAnInterruptedResizeCannotRestoreStaleGeometry() throws {
        let (panel, _) = try makePanel()
        let space = NSRect(x: 0, y: 0, width: 900, height: 900)
        XCTAssertNotNil(panel.grab(at: NSPoint(x: panelFrame.maxX - 1, y: 300), slack: 2, flipped: false))
        panel.frame = try XCTUnwrap(panel.drag(to: NSPoint(x: panelFrame.maxX + 79, y: 300), bounds: space, margin: 16))
        XCTAssertEqual(panel.frame, NSRect(x: 100, y: 80, width: 460, height: 600))
        let moved = NSRect(x: 40, y: 60, width: 400, height: 500)
        panel.settle(in: moved)
        let layer = try XCTUnwrap(panel.content.layer)
        XCTAssertNotNil(layer.animation(forKey: "settle.position"))
        panel.interruptResize()
        XCTAssertNil(layer.animation(forKey: "settle.position"))
        XCTAssertNil(layer.animation(forKey: "settle.bounds"))
        XCTAssertNil(panel.drag(to: NSPoint(x: 700, y: 300), bounds: space, margin: 16))
        XCTAssertEqual(panel.frame, moved)
        XCTAssertNotNil(panel.grab(at: NSPoint(x: moved.maxX - 1, y: 300), slack: 2, flipped: false))
        XCTAssertEqual(panel.drag(to: NSPoint(x: moved.maxX + 19, y: 300), bounds: space, margin: 16), NSRect(x: 40, y: 60, width: 420, height: 500))
        panel.settle(in: panelFrame)
        XCTAssertNotNil(panel.grab(at: NSPoint(x: panelFrame.minX, y: 300), slack: 2, flipped: false))
        XCTAssertNil(layer.animation(forKey: "settle.position"))
    }

    func testAPanelLaidOutInAnotherSpaceForgetsTheHeldEdge() throws {
        let (panel, _) = try makePanel()
        let space = NSRect(x: 0, y: 0, width: 1440, height: 900), smaller = NSRect(x: 0, y: 0, width: 1024, height: 700)
        let edge = NSPoint(x: panelFrame.maxX - 1, y: 300)
        for drags in [false, true] {
            panel.frame = panelFrame
            XCTAssertNotNil(panel.grab(at: edge, slack: 2, flipped: true))
            if drags {
                for x in [edge.x + 40, edge.x + 80] { panel.frame = try XCTUnwrap(panel.drag(to: NSPoint(x: x, y: 300), bounds: space, margin: 16)) }
                XCTAssertEqual(panel.frame, NSRect(x: 100, y: 80, width: 460, height: 600))
            }
            let placed = NSRect(x: 16, y: 40, width: 420, height: 560)
            panel.frame = placed
            XCTAssertNil(panel.drag(to: NSPoint(x: edge.x + 90, y: 300), bounds: smaller, margin: 16))
            XCTAssertEqual(panel.frame, placed)
        }
    }

    func testClosingDuringTheOpeningFlightTurnsAroundWithoutAJump() throws {
        let (panel, _) = try makePanel()
        let bubble = MorphState(rect: NSRect(x: 400, y: 600, width: 56, height: 56), cornerRadius: 28, openness: 0)
        let open = MorphState(rect: panelFrame, cornerRadius: panel.cornerRadius, openness: 1)
        let opening = MorphPlan(from: bubble, to: open, expanding: true), cut = opening.duration * 0.2
        let closing = MorphPlan(from: opening.state(at: cut), to: bubble, velocity: opening.velocity(at: cut), expanding: false)
        func fly(_ plan: MorphPlan) throws -> [String: [Double]] {
            let motion = AIFloatingAssistant.panelMotion("morph", .list(plan.times.map { .list(plan.state(at: $0).values.map(Value.double)) }), .list(plan.times.map { .double($0 / plan.duration) }),
                .double(plan.duration), .double(0), .list(open.values.map(Value.double)), [.double(428), .double(648)], [.double(0), .double(0)], [.double(76), .double(56)], [.double(0), .double(0)], .bool(false), .bool(plan.to.openness == 1))
            XCTAssertTrue(panel.content.handle("fly", [try XCTUnwrap(motion["icon"])]))
            return try XCTUnwrap(panel.content.element(id: "emblem")?.style.keyframes).values
        }
        let risen = try fly(opening), sunk = try fly(closing)
        let frame = Int((cut / MorphPlan.step).rounded())
        for key in ["opacity", "scale"] {
            let before = try XCTUnwrap(risen[key]), after = try XCTUnwrap(sunk[key])
            XCTAssertEqual(after[0], before[frame], accuracy: abs(before[frame + 1] - before[frame - 1]) + 1e-6, key)
            XCTAssertEqual(try XCTUnwrap(after.last), before[0], accuracy: 1e-6, key)
        }
        for (after, before) in zip(closing.velocity(at: 0).values, opening.velocity(at: cut).values) { XCTAssertEqual(after, before, accuracy: 1e-6) }
    }

    private final class ShownTrack: LoomKeyframeTarget {
        var frames: LoomKeyframes?
        init(_ page: any LoomPageView, _ id: String) { page.updateNow(); page.playKeyframes(of: id, onto: self) }
        func applyKeyframes(_ frames: LoomKeyframes, _ options: LoomKeyframeMirrorOptions, completion: (() -> Void)?) { self.frames = frames }
        func removeKeyframes() { frames = nil }
    }

    func testTheEmblemFliesInsideTheDocument() throws {
        let (panel, _) = try makePanel()
        let emblem = try XCTUnwrap(panel.content.element(id: "emblem"))
        XCTAssertEqual(panel.content.convert(panel.content.rect(of: emblem), to: panel.sheets).midX, panel.sheets.bounds.midX, accuracy: 0.5)
        let motion = AIFloatingAssistant.panelMotion("morph",
            [[.double(400), .double(600), .double(56), .double(56), .double(1), .double(0)], [.double(100), .double(80), .double(380), .double(600), .double(0.1), .double(1)]], [.double(0), .double(1)],
            .double(0.4), .double(0), [.double(100), .double(80), .double(380), .double(600), .double(0.1), .double(1)],
            [.double(428), .double(648)], [.double(0), .double(0)], [.double(76), .double(56)], [.double(0), .double(0)], .bool(false), .bool(true))
        XCTAssertTrue(panel.content.handle("fly", [try XCTUnwrap(motion["icon"])]))
        let frames = try XCTUnwrap(ShownTrack(panel.content, "emblem").frames)
        XCTAssertEqual(frames.values["opacity"], [1, 0])
        XCTAssertEqual(frames.values["scale"]?.first ?? 0, 380.0 / 56, accuracy: 1e-9)
        XCTAssertEqual(frames.duration, 0.4)
        panel.content.handle("fly", [.null])
        XCTAssertTrue(ShownTrack(panel.content, "emblem").frames?.values["opacity"]?.isEmpty ?? true)
    }

    func testTheHighlightFollowsItsTargetAndLeavesAfterItsFade() throws {
        _ = TestTheme.systemGlassOnce
        let environment = LoomUIEnvironment(overrideTrust: .app) { LoomUIContext(theme: .light, localize: { $0 }) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 600), styleMask: .borderless, backing: .buffered, defer: true)
        let content = try XCTUnwrap(window.contentView)
        func place(_ rect: NSRect) -> AIFloatingMessageHighlight.Place { .init(rect: rect, view: content, cornerRadius: 12) }
        weak var view: NSView?
        try autoreleasepool {
            let highlight = try XCTUnwrap(AIFloatingMessageHighlight(place(NSRect(x: 100, y: 300, width: 200, height: 60)), environment: environment, account: nil))
            view = highlight.screen.platformView
            XCTAssertEqual(highlight.screen.platformView.frame, NSRect(x: 82, y: 282, width: 236, height: 96))
            highlight.arm()
            highlight.follow(place(NSRect(x: 100, y: 220, width: 200, height: 60)))
            XCTAssertEqual(highlight.screen.platformView.frame, NSRect(x: 82, y: 202, width: 236, height: 96))
            highlight.follow(place(NSRect(x: 100, y: 200, width: 240, height: 90)))
            XCTAssertEqual(highlight.screen.slotValue("width"), .double(240))
            XCTAssertEqual(highlight.screen.slotValue("armed"), .bool(true))
            highlight.hide()
            XCTAssertNotNil(highlight.screen.platformView.superview)
        }
        let deadline = Date(timeIntervalSinceNow: 2)
        while view?.superview != nil, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        XCTAssertTrue(content.subviews.isEmpty)
        XCTAssertNil(view)
        let covers = [NSView(), NSView()]
        covers.forEach(content.addSubview)
        var lowest = place(NSRect(x: 100, y: 300, width: 200, height: 60))
        lowest.bottom = true
        let highlight = try XCTUnwrap(AIFloatingMessageHighlight(lowest, environment: environment, account: nil))
        XCTAssertEqual(content.subviews, [highlight.screen.platformView] + covers)
        XCTAssertEqual(highlight.screen.platformView.layer?.zPosition, 0)
    }
}
