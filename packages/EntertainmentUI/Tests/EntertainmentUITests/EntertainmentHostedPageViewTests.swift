#if canImport(AppKit)
import AppKit
#else
import Foundation
#endif
import LoomCompiler
import LoomCore
import LoomUI
import PlatformServices
import SharedCore
import XCTest
@testable import EntertainmentUI

final class EntertainmentHostedPageViewTests: XCTestCase {
    func directPage(_ id: String, _ nodes: [Node], frame: NSRect = .zero, media: LoomNativeControlFactory? = nil) -> LoomApplicationPage {
        let app = LoomApplicationPage(id: id, document: Document(nodes: nodes), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:], frame: frame, media: media, trust: .app)
        app.startSources()
        app.platformView.updateNow()
        return app
    }

    func pageHost(_ page: EntertainmentHostedPageControl, size: NSSize = NSSize(width: 350, height: 510)) -> LoomApplicationPage {
        directPage("entertainment.panel", [Node(kind: .media, props: [
            Prop(.image, .constant(.string("entertainment.page:stickers"))),
            Prop(.maxWidth, .constant(.string("infinity"))),
            Prop(.maxHeight, .constant(.string("infinity"))),
        ])], frame: NSRect(origin: .zero, size: size), media: { _, _ in page })
    }

    func testHostsTheExistingViewDirectlyAtTheFullPageSize() {
        let hosted = LoomPlatformView(frame: NSRect(x: 20, y: 12, width: 310, height: 490))
        hosted.autoresizingMask = [.width, .height, .minXMargin]
        let page = EntertainmentHostedPageControl(hosting: hosted)
        let host = pageHost(page), root = host.platformView!

        XCTAssertIdentical(page.nativeHost.appKitView, hosted)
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
        let hosted = LoomPlatformView(frame: .zero)
        let childPage = directPage("entertainment.stickers", [Node(kind: .text, props: [Prop(.text, .constant(.string("Page")))])]), child = childPage.platformView!
        hosted.addSubview(child)
        let page = EntertainmentHostedPageControl(hosting: hosted, scroll: child)
        let host = pageHost(page), root = host.platformView!
        var received: [LoomEventPhase] = []
        root.shouldScroll = { event in received.append(event.eventPhase); return false }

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
        let hostedPage = directPage("entertainment.stickers", [Node(kind: .text, props: [Prop(.text, .constant(.string("Page")))])]), hosted = hostedPage.platformView!
        let page = EntertainmentHostedPageControl(hosting: hosted, scroll: hosted)
        let previousHost = pageHost(page), previous = previousHost.platformView!
        let currentHost = pageHost(page), current = currentHost.platformView!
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

    #if canImport(AppKit)
    private func wheel(x: Int32, y: Int32, phase: Int64 = 0, momentum: Int64 = 0) throws -> NSEvent {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: phase == 0 && momentum == 0 ? 0 : 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        return try XCTUnwrap(NSEvent(cgEvent: event))
    }
    #else
    private func wheel(x: Int32, y: Int32, phase: Int64 = 0, momentum: Int64 = 0) throws -> LoomInputEvent {
        let phases: [Int64: PlatformScrollPhase] = [0: .none, 1: .began, 2: .active, 4: .ended, 8: .cancelled]
        let momentums: [Int64: PlatformScrollPhase] = [0: .none, 1: .began, 2: .active, 3: .ended]
        let event = DesktopInputEvent(typeMask: 0, kind: .scroll, scrollingDeltaX: CGFloat(x), scrollingDeltaY: CGFloat(y), hasPreciseScrollingDeltas: phase != 0 || momentum != 0,
                                      location: .zero, scrollPhase: try XCTUnwrap(phases[phase]), momentumScrollPhase: try XCTUnwrap(momentums[momentum]))
        return try XCTUnwrap(event.loomEvent)
    }
    #endif
}
