import XCTest
import AppKit
import WidgetSandbox
@testable import HTMLBubbles

final class WidgetContentSafeAreaTests: NovaTestCase {
    func testTimeBandIncludesBackingAndMarginAndMovesSides() {
        let size = CGSize(width: 61, height: 16)
        XCTAssertEqual(HTMLBubbleState.widgetContentSafeArea(timestampSize: size, overlays: true, rightToLeft: false), WidgetContentSafeArea(bottom: 24, cornerRight: 69))
        XCTAssertEqual(HTMLBubbleState.widgetContentSafeArea(timestampSize: size, overlays: true, rightToLeft: true), WidgetContentSafeArea(bottom: 24, cornerLeft: 69))
        XCTAssertEqual(HTMLBubbleState.widgetContentSafeArea(timestampSize: size, overlays: false, rightToLeft: false), WidgetContentSafeArea())
        XCTAssertEqual(HTMLBubbleState.widgetContentSafeArea(timestampSize: .zero, overlays: true, rightToLeft: false), WidgetContentSafeArea())
        XCTAssertEqual(HTMLBubbleState.widgetContentSafeArea(timestampSize: CGSize(width: 400, height: 100), overlays: true, rightToLeft: false), WidgetContentSafeArea(bottom: 64, cornerRight: 200))
    }

    func testStateAndNewBubbleKeepCaptionAndTimestampEdits() {
        _ = NSApplication.shared
        let state = HTMLBubbleState(html: "<p>safe area</p>", outgoing: false, engine: .twidget)
        let appearance = HTMLBubbleAppearance(key: "safe-area", css: "", dark: false, incoming: true)
        state.setWidgetContentSafeArea(timestampSize: CGSize(width: 61, height: 16), overlays: true, rightToLeft: false)
        XCTAssertEqual(state.widgetContentSafeArea, WidgetContentSafeArea(bottom: 24, cornerRight: 69))
        let bubble = state.twidgetBubble(appearance: appearance, width: 390)
        XCTAssertEqual(bubble.options.contentSafeArea, state.widgetContentSafeArea)
        state.setWidgetContentSafeArea(timestampSize: CGSize(width: 100, height: 16), overlays: false, rightToLeft: false)
        XCTAssertEqual(state.widgetContentSafeArea, WidgetContentSafeArea())
        XCTAssertEqual(bubble.options.contentSafeArea, WidgetContentSafeArea())
        state.setWidgetContentSafeArea(timestampSize: CGSize(width: 100, height: 16), overlays: true, rightToLeft: false)
        XCTAssertEqual(state.widgetContentSafeArea, WidgetContentSafeArea(bottom: 24, cornerRight: 108))
    }
    func testQueuedPreparationUpdateCannotReplaceANewerCaptionLayout() {
        _ = NSApplication.shared
        let state = HTMLBubbleState(html: "<p>safe area</p>", outgoing: false, engine: .twidget)
        let appearance = HTMLBubbleAppearance(key: "safe-area-race", css: "", dark: false, incoming: true)
        let bubble = state.twidgetBubble(appearance: appearance, width: 390)
        let queued = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            state.setWidgetContentSafeArea(timestampSize: CGSize(width: 61, height: 16), overlays: true, rightToLeft: false)
            queued.signal()
        }
        XCTAssertEqual(queued.wait(timeout: .now() + 2), .success)
        state.setWidgetContentSafeArea(timestampSize: CGSize(width: 61, height: 16), overlays: false, rightToLeft: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(state.widgetContentSafeArea, WidgetContentSafeArea())
        XCTAssertEqual(bubble.options.contentSafeArea, WidgetContentSafeArea())
    }

}
