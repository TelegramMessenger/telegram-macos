import Foundation
import XCTest
import WidgetSandbox
@testable import HTMLBubbles

final class WidgetContentSafeAreaTests: NovaTestCase {
    @MainActor
    func testStateAndNewBubbleKeepCaptionAndTimestampEdits() {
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
        state.setWidgetContentSafeArea(timestampSize: CGSize(width: 100, height: 16), overlays: true, rightToLeft: true)
        XCTAssertEqual(bubble.options.contentSafeArea, WidgetContentSafeArea(bottom: 24, cornerLeft: 108))
    }

    @MainActor
    func testQueuedPreparationUpdateCannotReplaceANewerCaptionLayout() {
        let state = HTMLBubbleState(html: "<p>safe area</p>", outgoing: false, engine: .twidget)
        let appearance = HTMLBubbleAppearance(key: "safe-area-race", css: "", dark: false, incoming: true)
        let bubble = state.twidgetBubble(appearance: appearance, width: 390)
        afterQueuedUpdate({
            state.setWidgetContentSafeArea(timestampSize: CGSize(width: 61, height: 16), overlays: true, rightToLeft: false)
        }, replace: {
            state.setWidgetContentSafeArea(timestampSize: CGSize(width: 61, height: 16), overlays: false, rightToLeft: false)
        })
        XCTAssertEqual(state.widgetContentSafeArea, WidgetContentSafeArea())
        XCTAssertEqual(bubble.options.contentSafeArea, WidgetContentSafeArea())
    }

    @MainActor
    func testQueuedProfileLayoutCannotReplaceNewerViewportAndInsets() {
        let state = HTMLBubbleState(html: "<p>profile</p>", outgoing: false, engine: .twidget)
        state.isProfilePage = true
        let appearance = HTMLBubbleAppearance(key: "profile-layout", css: "", dark: false, incoming: true)
        let bubble = state.twidgetBubble(appearance: appearance, width: 390)
        let safe = WidgetSafeArea(top: 32)
        afterQueuedUpdate({
            state.configureProfilePage(viewportHeight: 700, safeArea: WidgetSafeArea(top: 5), contentSafeArea: WidgetContentSafeArea(top: 64))
        }, replace: {
            state.configureProfilePage(viewportHeight: 580, safeArea: safe, contentSafeArea: WidgetContentSafeArea(top: 12))
            state.setWidgetContentSafeArea(timestampSize: CGSize(width: 61, height: 16), overlays: true, rightToLeft: false)
        })
        XCTAssertEqual(bubble.options.viewportHeight, 580)
        XCTAssertEqual(bubble.options.safeArea, safe)
        XCTAssertEqual(bubble.options.contentSafeArea, WidgetContentSafeArea(bottom: 24, cornerRight: 69))
    }

    private func afterQueuedUpdate(_ update: @escaping () -> Void, replace: () -> Void) {
        XCTAssertTrue(Thread.isMainThread)
        let queued = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { update(); queued.signal() }
        guard queued.wait(timeout: .now() + 2) == .success else { return XCTFail("Layout update did not enqueue") }
        replace()
        let drained = expectation(description: "queued layout delivered")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
    }
}
