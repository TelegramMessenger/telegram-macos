import Colors; import XCTest
import Cocoa
import WidgetSandbox
import TwidgetRenderer
@testable import HTMLBubbles

final class WidgetTextSelectionWindowTests: NovaTestCase {
    private static let html = #"<style>body{margin:0;background:#000}#t{margin:0;font:22px/32px sans-serif;color:#fff;user-select:text}</style><p id="t">Selectable words here one two three four five six seven eight nine ten eleven twelve thirteen fourteen</p>"#

    private final class Harness {
        let state: HTMLBubbleState
        let feed: WidgetFeedFixture
        let renderer: LiteHTMLWidgetRenderer
        var window: NSWindow { feed.window }
        var bubble: HTMLInteractiveBubble { feed.bubble }

        init() throws {
            _ = NSApplication.shared
            state = HTMLBubbleState(html: WidgetTextSelectionWindowTests.html, outgoing: false, engine: .twidget, selfContained: true)
            state.isWidgetMessage = true
            let appearance = HTMLBubbleAppearance(key: "selection-test", css: "", dark: true, incoming: true, textSelectionColor: PlatformColor(red: 1, green: 0, blue: 0, alpha: 1))
            feed = try WidgetFeedFixture(state: state, appearance: appearance, height: 600, window: { $0.appearance = NSAppearance(named: .darkAqua) })
            renderer = try feed.settledRenderer(state)
        }

        func close() {
            feed.close()
        }

        func firstLine(x: CGFloat) -> CGPoint {
            let view = renderer.view
            let y: CGFloat = view.isFlipped ? 16 : view.bounds.height - 16
            return view.convert(CGPoint(x: x, y: y), to: nil)
        }

        func send(_ type: NSEvent.EventType, _ location: CGPoint, clicks: Int = 1) {
            let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1)!
            window.sendEvent(event)
        }

        func redPixels() -> Int? {
            guard let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]), image.width > 0 else {
                return nil
            }
            let rep = NSBitmapImageRep(cgImage: image)
            var count = 0
            var y = 0
            while y < rep.pixelsHigh {
                var x = 0
                while x < rep.pixelsWide {
                    if let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.redComponent > 0.7, color.greenComponent < 0.3, color.blueComponent < 0.3 {
                        count += 1
                    }
                    x += 4
                }
                y += 4
            }
            return count
        }
    }

    func testDragThroughTheWindowSelectsAndHighlightsOnScreen() throws {
        let h = try Harness()
        defer { h.close() }
        let hitView = h.window.contentView?.hitTest(h.window.contentView!.convert(h.firstLine(x: 4), from: nil))
        let hitName = hitView.map { String(describing: type(of: $0)) } ?? "nil"
        let start = h.firstLine(x: 4)
        let end = h.firstLine(x: 300)
        h.send(.leftMouseDown, start)
        h.send(.leftMouseDragged, CGPoint(x: (start.x + end.x) / 2, y: start.y))
        h.send(.leftMouseDragged, end)
        h.send(.leftMouseUp, end)
        h.feed.pump(0.4)
        let text = h.state.twidgetSelectedText
        XCTAssertNotNil(text, "no selection after a window drag; hit view \(hitName)")
        XCTAssertTrue(HTMLInteractiveBubble.hasSelection(in: h.window.firstResponder))
        XCTAssertTrue(h.window.firstResponder === h.bubble.view, "first responder \(String(describing: h.window.firstResponder))")
        guard let red = h.redPixels() else {
            throw XCTSkip("no window capture (screen recording permission or locked screen)")
        }
        XCTAssertGreaterThan(red, 50, "selection highlight not on screen; hit view \(hitName), text \(text ?? "nil")")
    }
}
