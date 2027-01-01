import XCTest
import Cocoa
import LoomUI; import WidgetSandbox
import TwidgetRenderer
import TelegramCore
import PlatformServices
import WidgetRenderContract
import HTMLBubblePolicy
@testable import WidgetRenderXPC
@testable import WidgetRenderServer
@testable import HTMLBubbles

final class RemoteDocumentTests: NovaTestCase {
    private let helpers = HeadlessIsolatedHelpers()

    override func setUpWithError() throws {
        let service = WidgetRenderService()
        service.requiresSandbox = false
        RemoteWidgetRenderer.channels = channels(helpers) { service.renderer(on: $0) }
        TwidgetRemoteRendering.inProcessFactory = nil
    }

    override func tearDownWithError() throws {
        InProcessRendering.install()
        RemoteWidgetRenderer.channels = nil
        helpers.crash(WidgetServiceHelper.name)
    }

    private func channels(_ helpers: HeadlessIsolatedHelpers, _ accept: @escaping (IsolatedChannel) -> IsolatedChannel.Handlers?) -> IsolatedChannels {
        let service = IsolatedTransport(helper: WidgetServiceHelper.helper, backend: helpers)
        helpers.handleChannels(WidgetServiceHelper.name) { WidgetServiceHelper.host { accept($1) } }
        return WidgetServiceHelper.channels { service }
    }

    private func show(_ state: HTMLBubbleState, height: CGFloat) throws -> WidgetFeedFixture {
        let appearance = HTMLBubbleAppearance(key: "light-test", css: "", dark: false, incoming: true)
        return try WidgetFeedFixture(state: state, appearance: appearance, height: height, window: { $0.alphaValue = 0.01 })
    }

    func testABotDocumentIsDrawnByTheRenderService() throws {
        let html = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><style>body { margin: 0; } h1 { font: 600 24px system-ui; } .box { height: 200px; background: #2cb67d; }</style></head>
        <body><h1>Report</h1><p>Rendered outside Telegram</p><div class="box"></div><a href="https://example.com">Link</a></body></html>
        """
        let state = HTMLBubbleState(html: html, outgoing: false, engine: .twidget, selfContained: true)
        XCTAssertFalse(state.isWidgetMessage)
        let shown = try show(state, height: 400)
        defer { shown.close() }
        let remote = try XCTUnwrap(state.twidgetHost?.rendererObject as? RemoteWidgetRenderer, "a bot document was drawn in the app: \(String(describing: state.twidgetHost?.rendererObject))")
        shown.pump(10, until: { remote.framesShown > 0 })
        XCTAssertGreaterThan(remote.framesShown, 0, "no frame came back for the document: \(remote.deathReason ?? "alive")")
        let location = shown.bubble.view.convert(NSPoint(x: 40, y: 40), to: nil)
        let moved = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: shown.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        shown.bubble.view.mouseMoved(with: moved)
        shown.pump(0.3)
    }

    func testTheUnavailableWidgetPlaceholderIsDrawnByTheRenderService() throws {
        let state = HTMLWidgetStore.makeState(widget: TelegramMediaWidget(width: 0, height: 0, payload: Data([0xff])), outgoing: false)
        XCTAssertEqual(state.engine, .twidget)
        let shown = try show(state, height: 160)
        defer { shown.close() }
        XCTAssertTrue(state.twidgetHost?.rendererObject is RemoteWidgetRenderer)
    }

    func testWithoutTheServiceTheBubbleShowsANativePlaceholderAndNeverRendersInTheApp() throws {
        let working = RemoteWidgetRenderer.channels
        RemoteWidgetRenderer.channels = nil
        defer { RemoteWidgetRenderer.channels = working }
        XCTAssertFalse(TwidgetRemoteRendering.isAvailable)
        XCTAssertNil(TwidgetRemoteRendering.make(theme: "light", width: 300))
        let html = "<!DOCTYPE html><html><body><p>Hello</p></body></html>"
        let state = HTMLBubbleState(html: html, outgoing: false, engine: .twidget, selfContained: true)
        let appearance = HTMLBubbleAppearance(key: "light-test", css: "", dark: false, incoming: true)
        XCTAssertFalse(state.prepareRemoteTwidget(appearance: appearance, width: 412))
        let shown = try show(state, height: 160)
        defer { shown.close() }
        let renderer = state.twidgetHost?.rendererObject
        XCTAssertTrue(renderer is TwidgetUnavailableRenderer, "\(String(describing: renderer))")
        XCTAssertNil(state.twidgetHost?.diagnostics.dead)
        XCTAssertEqual(state.twidgetHost?.diagnostics.rendered, true)
        XCTAssertNotNil(((renderer as? TwidgetUnavailableRenderer)?.view as? any LoomPageView)?.pageRect(id: "unavailable"))
    }

    func testAServiceThatKeepsDyingEndsInThePlaceholderAndIsRetried() throws {
        let working = RemoteWidgetRenderer.channels
        RemoteWidgetRenderer.channels = channels(HeadlessIsolatedHelpers()) { _ in nil }
        let savedBackoff = HTMLBubbleState.serviceBackoffStart
        HTMLBubbleState.serviceBackoffStart = 1
        defer {
            HTMLBubbleState.serviceBackoffStart = savedBackoff
            RemoteWidgetRenderer.channels = working
        }
        let html = "<!DOCTYPE html><html><body><p>Hello</p></body></html>"
        let state = HTMLBubbleState(html: html, outgoing: false, engine: .twidget, selfContained: true)
        let shown = try show(state, height: 160)
        defer { shown.close() }
        shown.pump(15, until: { state.twidgetHost?.rendererObject is TwidgetUnavailableRenderer })
        XCTAssertTrue(state.isRenderServiceSuspended, "the bubble kept restarting a service that never answers")
        XCTAssertTrue(state.twidgetHost?.rendererObject is TwidgetUnavailableRenderer, "\(String(describing: state.twidgetHost?.rendererObject))")
        RemoteWidgetRenderer.channels = working
        shown.pump(10, until: { (state.twidgetHost?.rendererObject as? RemoteWidgetRenderer)?.framesShown ?? 0 > 0 })
        XCTAssertFalse(state.isRenderServiceSuspended)
        XCTAssertGreaterThan((state.twidgetHost?.rendererObject as? RemoteWidgetRenderer)?.framesShown ?? 0, 0, "the retry never came back to the service")
    }

    func testTheServiceBreakerBacksOffAndDoubles() {
        let now = CACurrentMediaTime()
        TwidgetRemoteRendering.resetServiceBackoffForTests()
        TwidgetRemoteRendering.serviceTripped(now: now - 5)
        let first = TwidgetRemoteRendering.servicePause.length
        TwidgetRemoteRendering.serviceTripped(now: now)
        XCTAssertEqual(TwidgetRemoteRendering.servicePause.length, min(first * 2, HTMLBubbleLayoutPolicy.serviceBackoffLimit))
        XCTAssertTrue(TwidgetRemoteRendering.inServiceBackoff)
        XCTAssertFalse(TwidgetRemoteRendering.canMake, "a widget opened during the service backoff")
        XCTAssertNil(TwidgetRemoteRendering.make(theme: "light", width: 300))
        for _ in 0..<10 {
            TwidgetRemoteRendering.serviceTripped(now: now)
        }
        XCTAssertEqual(TwidgetRemoteRendering.servicePause.length, HTMLBubbleLayoutPolicy.serviceBackoffLimit)
        TwidgetRemoteRendering.serviceTripped(now: now + 100_000)
        XCTAssertEqual(TwidgetRemoteRendering.servicePause.length, HTMLBubbleLayoutPolicy.serviceBackoffStart, "the backoff did not reset after a quiet period")
        TwidgetRemoteRendering.resetServiceBackoffForTests()
        XCTAssertFalse(TwidgetRemoteRendering.inServiceBackoff)
    }
}
