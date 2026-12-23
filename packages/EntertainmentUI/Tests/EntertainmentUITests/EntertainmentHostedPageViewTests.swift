import Cocoa
import LoomCore
import LoomUI
import XCTest
@testable import EntertainmentUI

final class EntertainmentHostedPageViewTests: XCTestCase {
    private func pageHost(_ page: EntertainmentHostedPageControl, size: NSSize = NSSize(width: 350, height: 510)) -> LoomView {
        let media = Node(kind: .media, props: [
            Prop(.image, .constant(.string("entertainment.page:emoji"))),
            Prop(.maxWidth, .constant(.string("infinity"))),
            Prop(.maxHeight, .constant(.string("infinity"))),
        ])
        let view = LoomView(document: Document(nodes: [media]), frame: NSRect(origin: .zero, size: size), media: { _, _ in page }, trust: .app)
        view.updateNow()
        return view
    }

    func testHostsTheExistingViewDirectlyAtTheFullPageSize() {
        let hosted = NSView(frame: NSRect(x: 20, y: 12, width: 310, height: 490))
        hosted.autoresizingMask = [.width, .height, .minXMargin]
        let page = EntertainmentHostedPageControl(hosting: hosted)
        let root = pageHost(page)

        XCTAssertIdentical(page.view, hosted)
        XCTAssertIdentical(hosted.superview, root)
        XCTAssertEqual(hosted.frame, root.bounds)

        for size in [NSSize(width: 351.3, height: 600), NSSize(width: 350, height: 744)] {
            root.setFrameSize(size)
            root.updateNow()
            XCTAssertEqual(hosted.frame.origin, .zero)
            XCTAssertEqual(hosted.frame.height, root.bounds.height)
            XCTAssertEqual(hosted.frame.width, root.bounds.width, accuracy: 0.5)
        }
        XCTAssertEqual(hosted.frame, root.bounds)
    }

    func testAxisLockKeepsHorizontalEventsOutOfTheHost() throws {
        let hosted = NSView(frame: .zero)
        let child = LoomView(document: Document(nodes: [Node(kind: .text, props: [Prop(.text, .constant(.string("Page")))])]), frame: .zero)
        hosted.addSubview(child)
        let page = EntertainmentHostedPageControl(hosting: hosted, scroll: child)
        let root = pageHost(page)
        var received: [NSEvent.Phase] = []
        root.shouldScroll = { event in received.append(event.phase); return false }

        child.scrollWheel(with: try wheel(x: 20, y: 2, phase: 1))
        child.scrollWheel(with: try wheel(x: 1, y: 20, phase: 2))
        child.scrollWheel(with: try wheel(x: 0, y: 0, phase: 4))
        XCTAssertTrue(received.isEmpty)

        child.scrollWheel(with: try wheel(x: 2, y: 20, phase: 1))
        child.scrollWheel(with: try wheel(x: 20, y: 1, phase: 2))
        child.scrollWheel(with: try wheel(x: 0, y: 0, phase: 8))
        XCTAssertEqual(received, [.began, .changed, .cancelled])

        child.scrollWheel(with: try wheel(x: 20, y: 2, momentum: 1))
        child.scrollWheel(with: try wheel(x: 1, y: 20, momentum: 2))
        child.scrollWheel(with: try wheel(x: 0, y: 0, momentum: 3))
        XCTAssertEqual(received, [.began, .changed, .cancelled])

        child.scrollWheel(with: try wheel(x: 20, y: 1))
        child.scrollWheel(with: try wheel(x: 1, y: 20))
        XCTAssertEqual(received, [.began, .changed, .cancelled, []])
    }

    func testAxisLockFollowsTheMountedPageToAnotherHost() throws {
        let hosted = LoomView(document: Document(nodes: [Node(kind: .text, props: [Prop(.text, .constant(.string("Page")))])]), frame: .zero)
        let page = EntertainmentHostedPageControl(hosting: hosted, scroll: hosted)
        let previous = pageHost(page)
        let current = pageHost(page)
        var previousEvents = 0
        var currentEvents = 0
        previous.shouldScroll = { _ in previousEvents += 1; return false }
        current.shouldScroll = { _ in currentEvents += 1; return false }
        XCTAssertIdentical(hosted.superview, current)

        hosted.scrollWheel(with: try wheel(x: 20, y: 2))
        hosted.scrollWheel(with: try wheel(x: 2, y: 20))

        XCTAssertEqual(previousEvents, 0)
        XCTAssertEqual(currentEvents, 1)
    }

    func testHostedAccessibilityChildrenRemainExposed() throws {
        let hosted = NSView(frame: .zero)
        let label = Node(kind: .text, props: [
            Prop(.text, .constant(.string("Emoji on the page"))),
            Prop(.accessibilityRole, .constant(.string("button"))),
        ])
        let child = LoomView(document: Document(nodes: [label]), frame: NSRect(x: 0, y: 0, width: 350, height: 510))
        hosted.addSubview(child)
        let root = pageHost(EntertainmentHostedPageControl(hosting: hosted))
        let window = NSWindow(contentRect: root.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = root
        defer { window.close() }

        let children = try XCTUnwrap(root.accessibilityChildren())
        XCTAssertIdentical(children.first as? NSView, hosted)
        let exposed = NSAccessibility.unignoredChildren(from: children)
        XCTAssertTrue(exposed.contains { view in
            (view as? NSAccessibilityElement)?.accessibilityLabel() == "Emoji on the page"
        })
    }

    private func wheel(x: Int32, y: Int32, phase: Int64 = 0, momentum: Int64 = 0) throws -> NSEvent {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: phase == 0 && momentum == 0 ? 0 : 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        return try XCTUnwrap(NSEvent(cgEvent: event))
    }
}
