import XCTest
import Cocoa
import WidgetSandbox
import TwidgetRenderer
@testable import HTMLBubbles

final class WidgetPointerStateTests: NovaTestCase {
    private func interactionHTML() throws -> String {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../third-party/widget-sandbox/packages/conformance/visual/11-interaction.html").standardized
        return try String(contentsOf: url, encoding: .utf8)
    }

    private final class Harness {
        let state: HTMLBubbleState
        let feed: WidgetFeedFixture
        let renderer: LiteHTMLWidgetRenderer
        var window: NSWindow { feed.window }
        var bubble: HTMLInteractiveBubble { feed.bubble }

        init(html: String) throws {
            state = HTMLBubbleState(html: html, outgoing: false, engine: .twidget, selfContained: true)
            state.isWidgetMessage = true
            let appearance = HTMLBubbleAppearance(key: "dark-test", css: "", dark: true, incoming: true)
            feed = try WidgetFeedFixture(state: state, appearance: appearance, height: 600, window: { $0.appearance = NSAppearance(named: .darkAqua) })
            renderer = try feed.settledRenderer(state)
        }

        func close() {
            feed.close()
        }

        func center(_ id: String) throws -> CGPoint {
            switch id {
            case "press":
                return CGPoint(x: 16, y: 116)
            case "hov":
                return CGPoint(x: 16, y: 248)
            default:
                throw XCTSkip("unknown target \(id)")
            }
        }

        func presented(_ point: CGPoint) -> [Int]? {
            let inWindow = renderer.view.convert(point, to: nil)
            guard let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]), image.width > 0 else {
                return nil
            }
            let rep = NSBitmapImageRep(cgImage: image)
            let scale = CGFloat(image.width) / window.frame.width
            guard let color = rep.colorAt(x: Int(inWindow.x * scale), y: Int((window.frame.height - inWindow.y) * scale))?.usingColorSpace(.sRGB) else {
                return nil
            }
            return [color.redComponent, color.greenComponent, color.blueComponent].map { Int(($0 * 255).rounded()) }
        }
    }

    func testTheBubbleViewNeverParsesAWidgetItselfOnPointerEvents() throws {
        let harness = try Harness(html: try interactionHTML())
        defer { harness.close() }
        let location = harness.bubble.view.convert(NSPoint(x: 40, y: 40), to: nil)
        let time = ProcessInfo.processInfo.systemUptime
        let number = harness.window.windowNumber
        let moved = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: location, modifierFlags: [], timestamp: time, windowNumber: number, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        let exited = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseExited, location: location, modifierFlags: [], timestamp: time, windowNumber: number, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        harness.bubble.view.mouseMoved(with: moved)
        harness.bubble.view.mouseExited(with: exited)
        harness.feed.pump(0.4)
    }

    func testHoverPaintsInsideABubbleWhenTheViewGetsTheMove() throws {
        let h = try Harness(html: try interactionHTML())
        defer { h.close() }
        let hov = try h.center("hov")
        guard let idle = h.presented(hov), idle != [0, 0, 0] else {
            throw XCTSkip("no window capture (screen recording permission or locked screen)")
        }
        let location = h.renderer.view.convert(hov, to: nil)
        let event = NSEvent.mouseEvent(with: .mouseMoved, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: h.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        h.renderer.view.mouseMoved(with: event)
        h.feed.pump(0.4)
        let hovered = try XCTUnwrap(h.presented(hov))
        XCTAssertGreaterThan(hovered[1], hovered[0] + 40, "\(hovered) is not green on screen (idle \(idle))")
    }
}
