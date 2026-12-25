#if !os(macOS)
import LoomSignalBridge
#endif
import LoomUI
import WidgetSandbox
import XCTest
@testable import HTMLBubbles

final class UnavailableWidgetTests: WidgetTestCase {
    private let appearance = HTMLBubbleAppearance(key: "unavailable", css: "", dark: false, incoming: true)

    #if !os(macOS)
    func testVisibleBubbleReclaimsSharedStateWhenTheOtherWindowLetsGo() throws {
        let size = CGSize(width: 300, height: 200)
        let chat = PortableWindow(size: size), other = PortableWindow(size: size)
        defer { withExtendedLifetime((chat, other)) {} }
        let first = try XCTUnwrap(HTMLInteractiveBubble()), second = try XCTUnwrap(HTMLInteractiveBubble())
        let state = HTMLBubbleState(html: "<p>widget</p>", outgoing: false, engine: .twidget, selfContained: true)
        chat.root.addSubview(first.view)
        first.update(state: state, appearance: appearance, maxWidth: size.width)
        XCTAssertTrue(state.twidgetHostChangedOwner === first)
        other.root.addSubview(second.view)
        second.update(state: state, appearance: appearance, maxWidth: size.width)
        XCTAssertTrue(state.twidgetHostChangedOwner === second)
        second.view.removeFromSuperview()
        XCTAssertTrue(state.twidgetHostChangedOwner === first)
    }
    #endif

    func testBubbleShowsThePlaceholderWhileThereIsNoWidgetService() throws {
        try XCTSkipUnless(HTMLWidgetSystem.runsWidgets, "no widget engine")
        try XCTSkipIf(TwidgetRemoteRendering.isAvailable || TwidgetRemoteRendering.inProcess != nil, "a renderer is installed")
        let state = HTMLBubbleState(html: "<p>widget</p>", outgoing: false, engine: .twidget, selfContained: true)
        let bubble = try XCTUnwrap(HTMLInteractiveBubble())
        bubble.view.frame = CGRect(x: 0, y: 0, width: 300, height: 200)
        var reported: CGSize?
        bubble.onContentChanged = { size, _ in reported = size }
        bubble.update(state: state, appearance: appearance, maxWidth: 300)
        let host = try XCTUnwrap(state.twidgetBubble(appearance: appearance, width: 300).ensureHost())
        XCTAssertTrue(host.rendererObject is TwidgetUnavailableRenderer)

        pump { host.diagnostics.height == TwidgetUnavailableRenderer.height }
        bubble.view.updateNow()

        let surface = try XCTUnwrap(HTMLWidgetSystem.mounted(state.twidgetHost?.view) as? LoomPlatformView)
        XCTAssertTrue(surface.isDescendant(of: bubble.view))
        XCTAssertEqual(reported?.height, TwidgetUnavailableRenderer.height)
        XCTAssertFalse(HTMLInteractiveBubble.hasSelection(in: bubble.view))
    }

    func testASystemWithoutAWidgetEngineStartsNoHostAndSaysSo() throws {
        try XCTSkipIf(HTMLWidgetSystem.runsWidgets, "a widget engine runs here")
        for engine in [HTMLRenderEngine.twidget, .webKit] {
            let state = HTMLBubbleState(html: "<p>widget</p>", outgoing: false, engine: engine, selfContained: true)
            let bubble = try XCTUnwrap(HTMLInteractiveBubble())
            bubble.view.frame = CGRect(x: 0, y: 0, width: 300, height: 200)
            bubble.update(state: state, appearance: appearance, maxWidth: 300)
            XCTAssertEqual(state.twidgetBubble(appearance: appearance, width: 300).slot.create?(), false)
            var measured = false
            state.measureTwidget(appearance: appearance, width: 300, timeout: 60) { measured = true }
            XCTAssertTrue(measured)
            bubble.view.updateNow()
            XCTAssertNil(state.twidgetHost)
            XCTAssertEqual(bubble.view.runtime.value(of: "runs"), .bool(false))
        }
    }

    func testPassivePreviewOwnsTheWidgetItShows() throws {
        let state = HTMLBubbleState(html: "<p>preview</p>", outgoing: false, engine: .twidget, selfContained: true)
        state.widgetPreview = true
        let preview = try XCTUnwrap(HTMLPassivePreview(state: state, appearance: appearance))
        preview.update(displaySize: CGSize(width: 160, height: 240), viewport: CGSize(width: 400, height: 600))
        XCTAssertEqual(preview.view.frame.size, CGSize(width: 160, height: 240))
        XCTAssertTrue(state.twidgetHostChangedOwner === preview)
        XCTAssertNil(HTMLPassivePreview(state: state, appearance: appearance))
    }
}
