import XCTest
import Cocoa
import WidgetSandbox
@testable import HTMLBubbles

final class WidgetFeedFixture {
    final class Space: WidgetFeedSpace {
        var slots: [WidgetFeedSlot] = []
        var feedViewport: CGRect { return CGRect(x: 0, y: 0, width: 440, height: 700) }
        var feedOnScreen: Bool { return true }
        func feedSlots(in rect: CGRect) -> [WidgetFeedSlot] { return slots }
    }

    let window: NSWindow
    let space = Space()
    let bubble: HTMLInteractiveBubble

    init(state: HTMLBubbleState, appearance: HTMLBubbleAppearance, height: CGFloat, window configure: (NSWindow) -> Void) throws {
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 440, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        configure(window)
        window.orderFrontRegardless()
        self.window = window
        let space = self.space
        do {
            let slot = try XCTUnwrap(state.twidgetSlot(appearance: appearance, width: 412, locate: { CGRect(x: 0, y: 0, width: 412, height: height) }))
            slot.space = space
            space.slots = [slot]
            WidgetFeed.shared.attach(space)
            WidgetFeed.shared.update()
            WidgetFeedFixture.pump(10, until: { state.twidgetHost?.diagnostics.loaded == true && state.twidgetHost?.diagnostics.rendered == true })
            bubble = try XCTUnwrap(HTMLInteractiveBubble())
        } catch {
            WidgetFeed.shared.detach(space)
            window.close()
            throw error
        }
        bubble.view.frame = NSRect(x: 14, y: 10, width: 412, height: height)
        window.contentView?.addSubview(bubble.view)
        bubble.update(state: state, appearance: appearance, maxWidth: 412)
        WidgetFeed.shared.update()
    }

    static func pump(_ seconds: TimeInterval, until: (() -> Bool)? = nil) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline && !(until?() ?? false) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    func pump(_ seconds: TimeInterval, until: (() -> Bool)? = nil) {
        WidgetFeedFixture.pump(seconds, until: until)
    }

    func settledRenderer<Renderer>(_ state: HTMLBubbleState) throws -> Renderer {
        pump(0.8)
        do {
            return try XCTUnwrap(state.twidgetHost?.rendererObject as? Renderer)
        } catch {
            close()
            throw error
        }
    }

    func close() {
        WidgetFeed.shared.detach(space)
        window.close()
    }
}
