import AppKit
import XCTest
import LoomAppKit; import FoundationUtils; import Colors
import WidgetSandbox
@testable import TwidgetRenderer
@testable import HTMLBubbles

final class WidgetResizePresentationTests: NovaTestCase {
    private final class VisibleWindow: NSWindow {
        override var isVisible: Bool { true }
        override var occlusionState: NSWindow.OcclusionState { .visible }
    }

    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    func testWidgetMenuTriggerKeepsTheNativeAnchor() throws {
        _ = NSApplication.shared
        let input = MacPlatform.makePlatformServices().input
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 150), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let content = try XCTUnwrap(window.contentView)
        let frame = CGRect(x: 21, y: 32, width: 100, height: 80)
        let anchor = CGRect(x: 4, y: 6, width: 12, height: 14)
        for view in [NSView(frame: frame), FlippedView(frame: frame)] {
            XCTAssertNil(HTMLBubbleMenus.trigger(at: anchor, in: view, input: input))
            content.addSubview(view)
            let event = try XCTUnwrap(HTMLBubbleMenus.trigger(at: anchor, in: view, input: input))
            let expected = view.convert(CGPoint(x: anchor.minX, y: view.isFlipped ? anchor.maxY : anchor.minY), to: nil)
            XCTAssertEqual(event.kind, .mouseDown)
            XCTAssertEqual(event.locationInWindow, expected)
            XCTAssertEqual(event.nativeEvent?.windowNumber, window.windowNumber)
            view.removeFromSuperview()
        }
    }

    private final class Space: WidgetFeedSpace {
        var slots: [WidgetFeedSlot] = []
        var onScreen = true
        var feedViewport: CGRect { CGRect(x: 0, y: 0, width: 420, height: 600) }
        var feedOnScreen: Bool { onScreen }
        func feedSlots(in rect: CGRect) -> [WidgetFeedSlot] { slots }
    }

    func testHotelWidgetRetainsRenderedContentAcrossAnimatedResizes() throws {
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../third-party/widget-sandbox/corpus/resize/3-grows-down/03-show-more.html").standardized
        let html = try String(contentsOf: url, encoding: .utf8)
        let appearance = HTMLBubbleAppearance(key: "resize-test", css: "", dark: false, incoming: true)
        let state = HTMLBubbleState(html: html, outgoing: false, engine: .twidget, selfContained: true)
        state.isWidgetMessage = true
        state.showsStats = false
        let window = VisibleWindow(contentRect: CGRect(x: 0, y: 0, width: 420, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let space = Space()
        let slot = try XCTUnwrap(state.twidgetSlot(appearance: appearance, width: 420, locate: { CGRect(x: 0, y: 0, width: 420, height: 600) }))
        slot.space = space
        space.slots = [slot]
        WidgetFeed.shared.attach(space)
        defer { WidgetFeed.shared.detach(space) }
        let view = try XCTUnwrap(HTMLInteractiveBubble())
        view.view.frame = CGRect(x: 0, y: 0, width: 420, height: 300)
        window.contentView?.addSubview(view.view)
        view.update(state: state, appearance: appearance, maxWidth: 420)
        let bubble = state.twidgetBubble(appearance: appearance, width: 420)
        let host = try XCTUnwrap(bubble.ensureHost())
        var targetHeight: CGFloat = 300
        view.onContentChanged = { [weak view] size, _ in
            guard let view = view, abs(size.height - targetHeight) > 0.5 else { return }
            targetHeight = size.height
            view.update(state: state, appearance: appearance, maxWidth: 420)
            ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeOut).updateFrame(view: view.view, frame: CGRect(origin: .zero, size: size))
        }
        WidgetFeed.shared.update()
        pump { host.diagnostics.loaded && host.diagnostics.rendered && targetHeight > 300 }
        let renderer = try XCTUnwrap(host.rendererObject as? LiteHTMLWidgetRenderer)
        for _ in 0..<9 {
            let previous = host.diagnostics.height
            let message = renderer.onMessage
            let event = "{\"type\":\"event\",\"trusted\":true,\"ev\":{\"type\":\"click\",\"targetId\":0,\"bubbles\":true}}"
            host.executor.async {
                let node = renderer.dom.nodes.values.first { $0.attribute("id") == "more" }!
                message?(event.replacingOccurrences(of: "\"targetId\":0", with: "\"targetId\":\(renderer.dom.publicId(node))"))
            }
            pump { abs(host.diagnostics.height - previous) > 0.5 }
            pump { abs(view.view.frame.height - host.diagnostics.height) < 0.5 }
            pump { abs(renderer.view.frame.height - view.view.frame.height) < 0.5 }
            XCTAssertTrue(renderer.view.isDescendant(of: view.view))
            XCTAssertFalse(renderer.view.isHiddenOrHasHiddenAncestor)
            XCTAssertEqual(renderer.view.frame.height, view.view.frame.height, accuracy: 0.5)
            XCTAssertGreaterThan(renderer.tileLayerCount, 0)
            XCTAssertNil(host.diagnostics.dead)
        }
    }

    func testRevenueTableKeepsItsActiveViewAfterReturningToChat() throws {
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../third-party/widget-sandbox/corpus/htmlbubbles-ported/03-stress-test/06-fuzz.html").standardized
        let state = HTMLBubbleState(html: try String(contentsOf: url), outgoing: false, engine: .twidget, selfContained: true)
        state.isWidgetMessage = true
        state.showsStats = false
        let appearance = HTMLBubbleAppearance(key: "table-lifecycle", css: "", dark: false, incoming: true)
        let window = VisibleWindow(contentRect: CGRect(x: 0, y: 0, width: 420, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let space = Space()
        let slot = try XCTUnwrap(state.twidgetSlot(appearance: appearance, width: 420, locate: { CGRect(x: 0, y: 0, width: 420, height: 500) }))
        slot.space = space
        space.slots = [slot]
        WidgetFeed.shared.attach(space)
        defer { WidgetFeed.shared.detach(space) }
        func makeView() throws -> HTMLInteractiveBubble {
            let view = try XCTUnwrap(HTMLInteractiveBubble())
            view.view.frame = CGRect(x: 0, y: 0, width: 420, height: 300)
            var targetHeight: CGFloat = 300
            window.contentView?.addSubview(view.view)
            view.onContentChanged = { [weak view] size, _ in
                guard let view, abs(targetHeight - size.height) > 0.5 else { return }
                targetHeight = size.height
                view.update(state: state, appearance: appearance, maxWidth: 420)
                ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeOut).updateFrame(view: view.view, frame: CGRect(origin: .zero, size: size))
            }
            view.update(state: state, appearance: appearance, maxWidth: 420)
            return view
        }
        var active = try makeView()
        var cached: [HTMLInteractiveBubble] = []
        let bubble = state.twidgetBubble(appearance: appearance, width: 420)
        let host = try XCTUnwrap(bubble.ensureHost())
        WidgetFeed.shared.update()
        pump { host.diagnostics.loaded && host.diagnostics.rendered && host.diagnostics.height > 0 }
        let renderer = try XCTUnwrap(host.rendererObject as? LiteHTMLWidgetRenderer)
        for cycle in 0..<5 {
            if cycle > 0 {
                space.onScreen = false
                active.view.removeFromSuperview()
                cached.append(active)
                WidgetFeed.shared.update()
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                active = try makeView()
                space.onScreen = true
                WidgetFeed.shared.update()
                pump { renderer.view.isDescendant(of: active.view) }
            }
            let previous = host.diagnostics.height
            host.executor.async {
                let node = renderer.dom.nodes.values.first { $0.attribute("data-action") == "expand" && $0.attribute("data-value") == "0" }!
                let id = renderer.dom.publicId(node)
                renderer.noteUserInput()
                renderer.onMessage?("{\"type\":\"event\",\"trusted\":true,\"ev\":{\"type\":\"click\",\"targetId\":\(id),\"bubbles\":true}}")
            }
            pump { abs(host.diagnostics.height - previous) > 0.5 }
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            XCTAssertTrue(renderer.view.isDescendant(of: active.view), "cycle \(cycle): the live renderer moved into a cached chat view")
            XCTAssertTrue(state.twidgetHostChangedOwner === active)
            XCTAssertNil(host.diagnostics.dead)
            let context = try XCTUnwrap(CGContext(data: nil, width: 420, height: 900, bitsPerComponent: 8, bytesPerRow: 420 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 420, height: 900))
            context.clip(to: active.view.bounds)
            try XCTUnwrap(active.view.layer).render(in: context)
            let pixels = [UInt8](try XCTUnwrap(context.makeImage()?.dataProvider?.data) as Data)
            var headerPixels = 0
            for index in stride(from: 0, to: 420 * 900 * 4, by: 4) {
                if Int(pixels[index + 2]) > Int(pixels[index]) + 30 { headerPixels += 1 }
            }
            XCTAssertGreaterThan(headerPixels, 1500, "cycle \(cycle): the visible table became blank")
        }
        active.view.removeFromSuperview()
        let returning = cached.removeFirst()
        window.contentView?.addSubview(returning.view)
        returning.update(state: state, appearance: appearance, maxWidth: 420)
        XCTAssertTrue(state.visibility === returning)
        XCTAssertTrue(state.twidgetHostChangedOwner === returning)
        XCTAssertTrue(renderer.view.isDescendant(of: returning.view))
        withExtendedLifetime(cached) {}
    }

    func testOffscreenChatViewDoesNotTakeTheWidgetFromTheShownOne() throws {
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../third-party/widget-sandbox/corpus/resize/3-grows-down/03-show-more.html").standardized
        let state = HTMLBubbleState(html: try String(contentsOf: url, encoding: .utf8), outgoing: false, engine: .twidget, selfContained: true)
        state.isWidgetMessage = true
        state.showsStats = false
        let appearance = HTMLBubbleAppearance(key: "offscreen-owner", css: "", dark: false, incoming: true)
        let window = VisibleWindow(contentRect: CGRect(x: 0, y: 0, width: 420, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let space = Space()
        let slot = try XCTUnwrap(state.twidgetSlot(appearance: appearance, width: 420, locate: { CGRect(x: 0, y: 0, width: 420, height: 300) }))
        slot.space = space
        space.slots = [slot]
        WidgetFeed.shared.attach(space)
        defer { WidgetFeed.shared.detach(space) }
        let shown = try XCTUnwrap(HTMLInteractiveBubble())
        shown.view.frame = CGRect(x: 0, y: 0, width: 420, height: 300)
        window.contentView?.addSubview(shown.view)
        shown.update(state: state, appearance: appearance, maxWidth: 420)
        let host = try XCTUnwrap(state.twidgetBubble(appearance: appearance, width: 420).ensureHost())
        WidgetFeed.shared.update()
        pump { host.diagnostics.loaded && host.diagnostics.rendered }
        let renderer = try XCTUnwrap(host.rendererObject as? LiteHTMLWidgetRenderer)
        pump { renderer.view.isDescendant(of: shown.view) }

        let offscreen = try XCTUnwrap(HTMLInteractiveBubble())
        offscreen.view.frame = CGRect(x: 0, y: 0, width: 420, height: 300)
        offscreen.update(state: state, appearance: appearance, maxWidth: 420)
        XCTAssertTrue(state.twidgetHostChangedOwner === shown)
        XCTAssertTrue(state.visibility === shown)
        XCTAssertTrue(renderer.view.isDescendant(of: shown.view))

        let queued = try XCTUnwrap(HTMLInteractiveBubble())
        queued.view.frame = CGRect(x: 0, y: 0, width: 420, height: 300)
        queued.view.isHidden = true
        window.contentView?.addSubview(queued.view)
        queued.update(state: state, appearance: appearance, maxWidth: 420)
        XCTAssertTrue(renderer.view.isDescendant(of: shown.view))

        shown.view.removeFromSuperview()
        offscreen.update(state: state, appearance: appearance, maxWidth: 420)
        XCTAssertTrue(state.twidgetHostChangedOwner === offscreen)

        window.contentView?.addSubview(shown.view)
        XCTAssertTrue(state.twidgetHostChangedOwner === shown)
        XCTAssertTrue(state.visibility === shown)
        XCTAssertTrue(renderer.view.isDescendant(of: shown.view))

        shown.view.removeFromSuperview()
        queued.view.isHidden = false
        XCTAssertTrue(state.twidgetHostChangedOwner === queued)
        XCTAssertTrue(renderer.view.isDescendant(of: queued.view))
        withExtendedLifetime(offscreen) {}
    }
}
