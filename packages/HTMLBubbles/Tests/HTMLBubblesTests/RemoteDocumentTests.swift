import XCTest
import Cocoa
import WidgetSandbox
import TwidgetRenderer
import TelegramCore
@testable import WidgetRenderXPC
@testable import WidgetRenderServer
@testable import HTMLBubbles

final class RemoteDocumentTests: NovaTestCase {
    final class Space: WidgetFeedSpace {
        var slots: [WidgetFeedSlot] = []
        var feedViewport: CGRect { return CGRect(x: 0, y: 0, width: 440, height: 700) }
        var feedOnScreen: Bool { return true }
        func feedSlots(in rect: CGRect) -> [WidgetFeedSlot] { return slots }
    }

    private var listener: NSXPCListener!
    private var service: WidgetRenderService!

    override func setUpWithError() throws {
        service = WidgetRenderService()
        service.requiresSandbox = false
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        RemoteWidgetRenderer.endpoint = listener.endpoint
        TwidgetRemoteRendering.inProcessFactory = nil
    }

    override func tearDownWithError() throws {
        InProcessRendering.install()
        listener.invalidate()
        RemoteWidgetRenderer.endpoint = nil
    }

    private func pump(_ seconds: TimeInterval, until: (() -> Bool)? = nil) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline && !(until?() ?? false) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func show(_ state: HTMLBubbleState, height: CGFloat) throws -> (window: NSWindow, space: Space, bubble: HTMLInteractiveBubble) {
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 440, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.orderFrontRegardless()
        let appearance = HTMLBubbleAppearance(key: "light-test", css: "", dark: false, incoming: true)
        let space = Space()
        let slot = try XCTUnwrap(state.twidgetSlot(appearance: appearance, width: 412, locate: { CGRect(x: 0, y: 0, width: 412, height: height) }))
        slot.space = space
        space.slots = [slot]
        WidgetFeed.shared.attach(space)
        WidgetFeed.shared.update()
        pump(10, until: { state.twidgetHost?.diagnostics.loaded == true && state.twidgetHost?.diagnostics.rendered == true })
        let bubble = try XCTUnwrap(HTMLInteractiveBubble())
        bubble.view.frame = NSRect(x: 14, y: 10, width: 412, height: height)
        window.contentView?.addSubview(bubble.view)
        bubble.update(state: state, appearance: appearance, maxWidth: 412)
        WidgetFeed.shared.update()
        return (window, space, bubble)
    }

    func testABotDocumentIsDrawnByTheRenderService() throws {
        let html = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><style>body { margin: 0; } h1 { font: 600 24px system-ui; } .box { height: 200px; background: #2cb67d; }</style></head>
        <body><h1>Report</h1><p>Rendered outside Telegram</p><div class="box"></div><a href="https://example.com">Link</a></body></html>
        """
        let state = HTMLBubbleState(html: html, outgoing: false, engine: .twidget, selfContained: true)
        XCTAssertFalse(state.isWidgetMessage)
        let shown = try show(state, height: 400)
        defer {
            WidgetFeed.shared.detach(shown.space)
            shown.window.close()
        }
        let remote = try XCTUnwrap(state.twidgetHost?.rendererObject as? RemoteWidgetRenderer, "a bot document was drawn in the app: \(String(describing: state.twidgetHost?.rendererObject))")
        pump(10, until: { remote.framesShown > 0 })
        XCTAssertGreaterThan(remote.framesShown, 0, "no frame came back for the document: \(remote.deathReason ?? "alive")")
        let location = shown.bubble.view.convert(NSPoint(x: 40, y: 40), to: nil)
        let moved = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: shown.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        shown.bubble.view.mouseMoved(with: moved)
        pump(0.3)
    }

    func testTheUnavailableWidgetPlaceholderIsDrawnByTheRenderService() throws {
        let state = HTMLWidgetStore.makeState(widget: TelegramMediaWidget(width: 0, height: 0, payload: Data([0xff])), outgoing: false)
        XCTAssertEqual(state.engine, .twidget)
        let shown = try show(state, height: 160)
        defer {
            WidgetFeed.shared.detach(shown.space)
            shown.window.close()
        }
        XCTAssertTrue(state.twidgetHost?.rendererObject is RemoteWidgetRenderer)
    }

    func testWithoutTheServiceTheBubbleShowsANativePlaceholderAndNeverRendersInTheApp() throws {
        let endpoint = RemoteWidgetRenderer.endpoint
        let serviceName = RemoteWidgetRenderer.serviceName
        RemoteWidgetRenderer.endpoint = nil
        RemoteWidgetRenderer.serviceName = nil
        defer {
            RemoteWidgetRenderer.endpoint = endpoint
            RemoteWidgetRenderer.serviceName = serviceName
        }
        let logs = NSTemporaryDirectory() + "html-bubbles-tests-log"
        let logger = Logger(rootPath: logs, basePath: logs)
        logger.logToFile = false
        logger.logToConsole = false
        Logger.setSharedLogger(logger)
        XCTAssertFalse(TwidgetRemoteRendering.isAvailable)
        XCTAssertNil(TwidgetRemoteRendering.make(theme: "light", width: 300))
        let html = "<!DOCTYPE html><html><body><p>Hello</p></body></html>"
        let state = HTMLBubbleState(html: html, outgoing: false, engine: .twidget, selfContained: true)
        let appearance = HTMLBubbleAppearance(key: "light-test", css: "", dark: false, incoming: true)
        XCTAssertFalse(state.prepareRemoteTwidget(appearance: appearance, width: 412))
        let shown = try show(state, height: 160)
        defer {
            WidgetFeed.shared.detach(shown.space)
            shown.window.close()
        }
        let renderer = state.twidgetHost?.rendererObject
        XCTAssertTrue(renderer is TwidgetUnavailableRenderer, "\(String(describing: renderer))")
        XCTAssertNil(state.twidgetHost?.diagnostics.dead)
        XCTAssertEqual(state.twidgetHost?.diagnostics.rendered, true)
        let label = (renderer as? TwidgetUnavailableRenderer)?.view.subviews.compactMap { $0 as? NSTextField }.first
        XCTAssertEqual(label?.stringValue.isEmpty, false)
    }

    final class Refuser: NSObject, NSXPCListenerDelegate {
        func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
            return false
        }
    }

    func testAServiceThatKeepsDyingEndsInThePlaceholderAndIsRetried() throws {
        let logs = NSTemporaryDirectory() + "html-bubbles-tests-log"
        let logger = Logger(rootPath: logs, basePath: logs)
        logger.logToFile = false
        logger.logToConsole = false
        Logger.setSharedLogger(logger)
        let refuser = Refuser()
        let refusing = NSXPCListener.anonymous()
        refusing.delegate = refuser
        refusing.resume()
        defer { refusing.invalidate() }
        let working = RemoteWidgetRenderer.endpoint
        RemoteWidgetRenderer.endpoint = refusing.endpoint
        let savedBackoff = HTMLBubbleState.serviceBackoffStart
        HTMLBubbleState.serviceBackoffStart = 1
        defer {
            HTMLBubbleState.serviceBackoffStart = savedBackoff
            RemoteWidgetRenderer.endpoint = working
        }
        let html = "<!DOCTYPE html><html><body><p>Hello</p></body></html>"
        let state = HTMLBubbleState(html: html, outgoing: false, engine: .twidget, selfContained: true)
        let shown = try show(state, height: 160)
        defer {
            WidgetFeed.shared.detach(shown.space)
            shown.window.close()
        }
        pump(15, until: { state.twidgetHost?.rendererObject is TwidgetUnavailableRenderer })
        XCTAssertTrue(state.isRenderServiceSuspended, "the bubble kept restarting a service that never answers")
        XCTAssertTrue(state.twidgetHost?.rendererObject is TwidgetUnavailableRenderer, "\(String(describing: state.twidgetHost?.rendererObject))")
        RemoteWidgetRenderer.endpoint = working
        pump(10, until: { (state.twidgetHost?.rendererObject as? RemoteWidgetRenderer)?.framesShown ?? 0 > 0 })
        XCTAssertFalse(state.isRenderServiceSuspended)
        XCTAssertGreaterThan((state.twidgetHost?.rendererObject as? RemoteWidgetRenderer)?.framesShown ?? 0, 0, "the retry never came back to the service")
    }

    func testTheServiceBreakerBacksOffAndDoubles() {
        let now = CACurrentMediaTime()
        TwidgetRemoteRendering.resetServiceBackoffForTests()
        TwidgetRemoteRendering.serviceTripped(now: now - 5)
        let first = TwidgetRemoteRendering.serviceBackoff
        TwidgetRemoteRendering.serviceTripped(now: now)
        XCTAssertEqual(TwidgetRemoteRendering.serviceBackoff, min(first * 2, TwidgetRemoteRendering.serviceBackoffLimit))
        XCTAssertTrue(TwidgetRemoteRendering.inServiceBackoff)
        XCTAssertFalse(TwidgetRemoteRendering.canMake, "a widget opened during the service backoff")
        XCTAssertNil(TwidgetRemoteRendering.make(theme: "light", width: 300))
        for _ in 0..<10 {
            TwidgetRemoteRendering.serviceTripped(now: now)
        }
        XCTAssertEqual(TwidgetRemoteRendering.serviceBackoff, TwidgetRemoteRendering.serviceBackoffLimit)
        TwidgetRemoteRendering.serviceTripped(now: now + 100_000)
        XCTAssertEqual(TwidgetRemoteRendering.serviceBackoff, TwidgetRemoteRendering.serviceBackoffStart, "the backoff did not reset after a quiet period")
        TwidgetRemoteRendering.resetServiceBackoffForTests()
        XCTAssertFalse(TwidgetRemoteRendering.inServiceBackoff)
    }
}
