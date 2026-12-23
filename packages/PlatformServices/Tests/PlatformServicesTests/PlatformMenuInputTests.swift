import Foundation
import PlatformServices
import XCTest

final class PlatformMenuInputTests: XCTestCase {
    private final class FakeWindow: PlatformWindow {
        var frame: CGRect
        var isKeyWindow = true
        var canBecomeKey = true
        var windowNumber: Int
        var backingScaleFactor: CGFloat
        var visibleScreenFrame: CGRect?
        var contentHost: PlatformHost?
        var pointerLocation: CGPoint = .zero
        var isExposed = true

        init(frame: CGRect = CGRect(x: 0, y: 0, width: 800, height: 600), windowNumber: Int = 1, backingScaleFactor: CGFloat = 1) {
            self.frame = frame
            self.windowNumber = windowNumber
            self.backingScaleFactor = backingScaleFactor
            self.visibleScreenFrame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        }

        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { true }
        func convertToScreen(_ rect: CGRect) -> CGRect {
            rect.offsetBy(dx: frame.origin.x, dy: frame.origin.y)
        }
        func convertFromScreen(_ rect: CGRect) -> CGRect {
            rect.offsetBy(dx: -frame.origin.x, dy: -frame.origin.y)
        }
        func host(at point: CGPoint) -> PlatformHost? { contentHost }
    }

    private final class FakeHost: PlatformHost {
        var frame: CGRect
        var bounds: CGRect
        var exposedBounds: CGRect { bounds }
        var isConcealed = false
        var isFlipped = true
        weak var hostWindow: PlatformWindow?
        weak var parentHost: PlatformHost?
        var isHidden = false

        init(frame: CGRect, bounds: CGRect? = nil, window: PlatformWindow? = nil, parent: PlatformHost? = nil) {
            self.frame = frame
            self.bounds = bounds ?? CGRect(origin: .zero, size: frame.size)
            self.hostWindow = window
            self.parentHost = parent
        }

        func isWithin(_ ancestor: PlatformHost) -> Bool {
            var cursor: PlatformHost? = self
            while let current = cursor {
                if current === ancestor { return true }
                cursor = current.parentHost
            }
            return false
        }

        func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint {
            let inWindow = toWindow(point)
            guard let target = target else { return inWindow }
            return target.point(inWindow, fromHost: nil)
        }

        func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint {
            let inWindow = source?.point(point, toHost: nil) ?? point
            let origin = toWindow(.zero)
            return CGPoint(x: inWindow.x - origin.x, y: inWindow.y - origin.y)
        }

        func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect {
            CGRect(origin: point(rect.origin, toHost: target), size: rect.size)
        }

        func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect {
            CGRect(origin: point(rect.origin, fromHost: source), size: rect.size)
        }

        func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?) {}
        func removeFromSuperview() {}
        func deliver(_ event: PlatformInputEvent) {}
        func observeLayout(_ changed: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation({}) }

        private func toWindow(_ local: CGPoint) -> CGPoint {
            var point = CGPoint(x: local.x - bounds.origin.x + frame.origin.x, y: local.y - bounds.origin.y + frame.origin.y)
            var cursor = parentHost
            while let parent = cursor {
                point = CGPoint(x: point.x - parent.bounds.origin.x + parent.frame.origin.x, y: point.y - parent.bounds.origin.y + parent.frame.origin.y)
                cursor = parent.parentHost
            }
            return point
        }
    }

    private final class FakeDesktopHost: DesktopInputHost {
        var currentEvent: DesktopInputEvent?
        var mouseLocation: CGPoint = .zero
        var pressedMouseButtons: Int = 0
        var keyboardLanguages: [String] = []
        var keyboardLanguage: String?
        var keyboardSelectionDidChange = Notification.Name("PlatformMenuInputTests.keyboardSelectionDidChange")
        var idleTime: TimeInterval = 0
        var posted: [(event: DesktopInputEvent, atStart: Bool)] = []

        func postEvent(_ event: DesktopInputEvent, atStart: Bool) {
            posted.append((event, atStart))
        }
    }

    private struct PresentedMenu {
        let window: PlatformWindow
        let windowAnchor: CGPoint
        let screenAnchor: CGPoint
        let backingScaleFactor: CGFloat
        let event: PlatformInputEvent
        let items: [String]
    }

    private final class PortableMenuPresenter {
        private let input: PlatformInput
        private(set) var presentations: [PresentedMenu] = []
        private(set) var sendCount = 0
        private var activeTriggerID: Int?

        init(input: PlatformInput) {
            self.input = input
        }

        @discardableResult
        func present(
            items: [String],
            for host: PlatformHost,
            at localPoint: CGPoint,
            triggerID: Int,
            synthesizedKind: PlatformEventKind? = nil,
            modifiers: PlatformModifierFlags = [],
            timestamp: TimeInterval = 100
        ) -> Bool {
            guard activeTriggerID != triggerID else { return false }
            guard !items.isEmpty, let window = host.hostWindow else { return false }
            let windowAnchor = host.point(localPoint, toHost: nil)
            let event: PlatformInputEvent?
            if let synthesizedKind = synthesizedKind {
                event = input.pointerEvent(PlatformPointerEventRequest(
                    kind: synthesizedKind,
                    location: windowAnchor,
                    window: window,
                    timestamp: timestamp,
                    clickCount: 1,
                    modifiers: modifiers
                ))
            } else {
                event = input.pressEvent(in: window, at: windowAnchor)
            }
            guard let resolved = event else { return false }
            activeTriggerID = triggerID
            let screenRect = window.convertToScreen(CGRect(origin: windowAnchor, size: .zero))
            presentations.append(PresentedMenu(
                window: window,
                windowAnchor: windowAnchor,
                screenAnchor: screenRect.origin,
                backingScaleFactor: window.backingScaleFactor,
                event: resolved,
                items: items
            ))
            return true
        }

        func sendMessage() {
            sendCount += 1
        }
    }

    func testPointerEventRequestCarriesAllFieldsForHeadlessAndDesktopInput() throws {
        let window = FakeWindow(frame: CGRect(x: 40, y: 60, width: 500, height: 400), windowNumber: 42, backingScaleFactor: 2)
        let otherWindow = FakeWindow(windowNumber: 43)
        let headless = HeadlessApplication()
        let desktop = DesktopInput(host: FakeDesktopHost())
        let kinds: [PlatformEventKind] = [.mouseDown, .mouseUp, .rightMouseDown, .rightMouseUp]
        let modifiers: PlatformModifierFlags = [.shift, .control, .option, .command]
        let anchor = CGPoint(x: 123.5, y: 247.25)

        for (index, kind) in kinds.enumerated() {
            let timestamp = 1000.5 + Double(index)
            let clickCount = index + 1
            let request = PlatformPointerEventRequest(
                kind: kind,
                location: anchor,
                window: window,
                timestamp: timestamp,
                clickCount: clickCount,
                modifiers: modifiers
            )
            let sameRequest = PlatformPointerEventRequest(
                kind: kind,
                location: anchor,
                window: window,
                timestamp: timestamp,
                clickCount: clickCount,
                modifiers: modifiers
            )
            let differentWindowRequest = PlatformPointerEventRequest(
                kind: kind,
                location: anchor,
                window: otherWindow,
                timestamp: timestamp,
                clickCount: clickCount,
                modifiers: modifiers
            )
            XCTAssertEqual(request, sameRequest)
            XCTAssertNotEqual(request, differentWindowRequest)

            let headlessEvent = try XCTUnwrap(headless.pointerEvent(request))
            XCTAssertEqual(headlessEvent.kind, kind)
            XCTAssertTrue(headlessEvent.hostWindow === window)
            XCTAssertEqual(headlessEvent.locationInWindow, anchor)
            XCTAssertEqual(headlessEvent.timestamp, timestamp)
            XCTAssertEqual(headlessEvent.clickCount, clickCount)
            XCTAssertEqual(headlessEvent.modifiers, modifiers)

            let desktopEvent = try XCTUnwrap(desktop.pointerEvent(request) as? DesktopInputEvent)
            XCTAssertEqual(desktopEvent.kind, kind)
            XCTAssertEqual(desktopEvent.typeMask, DesktopInputEvent.mask(for: kind))
            XCTAssertTrue(desktopEvent.hostWindow === window)
            XCTAssertEqual(desktopEvent.locationInWindow, anchor)
            XCTAssertEqual(desktopEvent.timestamp, timestamp)
            XCTAssertEqual(desktopEvent.clickCount, clickCount)
            XCTAssertEqual(desktopEvent.modifiers, modifiers)
        }

        XCTAssertEqual(headless.recordedPointerRequests.count, kinds.count)
        XCTAssertEqual(headless.recordedPointerRequests.map(\.kind), kinds)

        let stripped = try XCTUnwrap(headless.pointerEvent(.rightMouseDown, at: anchor, in: window, timestamp: 42, clickCount: 2, modifiers: [.shift, .control, .numericPad])?.removingModifiers([.control]))
        XCTAssertEqual(stripped.modifiers, [.shift, .numericPad])
        XCTAssertEqual(stripped.kind, .rightMouseDown)
        XCTAssertTrue(stripped.hostWindow === window)
        XCTAssertEqual(stripped.locationInWindow, anchor)
        XCTAssertEqual(stripped.timestamp, 42)
        XCTAssertEqual(stripped.clickCount, 2)
    }

    func testPressEventLiveEventPrecedenceAndFallback() throws {
        let primaryWindow = FakeWindow(windowNumber: 10)
        let secondaryWindow = FakeWindow(windowNumber: 11)
        let headless = HeadlessApplication()
        let fallbackAnchor = CGPoint(x: 88, y: 44)

        for mouseKind in [PlatformEventKind.mouseDown, .mouseUp, .rightMouseDown, .rightMouseUp] {
            headless.resetInputRecorder()
            let liveEvent = HeadlessInputEvent(
                kind: mouseKind,
                timestamp: 55.25,
                hostWindow: primaryWindow,
                clickCount: 1,
                modifiers: [.control],
                locationInWindow: CGPoint(x: 12, y: 34)
            )
            headless.stubbedCurrentEvent = liveEvent
            let resolved = try XCTUnwrap(headless.pressEvent(in: primaryWindow, at: fallbackAnchor))
            XCTAssertTrue(resolved === liveEvent)
            XCTAssertTrue(headless.recordedPointerRequests.isEmpty)
        }

        headless.resetInputRecorder()
        headless.stubbedCurrentEvent = nil
        let nilFallback = try XCTUnwrap(headless.pressEvent(in: primaryWindow, at: fallbackAnchor))
        XCTAssertEqual(nilFallback.kind, .mouseDown)
        XCTAssertTrue(nilFallback.hostWindow === primaryWindow)
        XCTAssertEqual(nilFallback.locationInWindow, fallbackAnchor)
        XCTAssertEqual(headless.recordedPointerRequests.count, 1)

        headless.resetInputRecorder()
        headless.stubbedCurrentEvent = HeadlessInputEvent(
            kind: .keyDown,
            timestamp: 70,
            hostWindow: primaryWindow,
            clickCount: 0,
            keyPress: 0x31,
            modifiers: [.command],
            locationInWindow: CGPoint(x: 1, y: 1)
        )
        let keyFallback = try XCTUnwrap(headless.pressEvent(in: primaryWindow, at: fallbackAnchor))
        XCTAssertEqual(keyFallback.kind, .mouseDown)
        XCTAssertTrue(keyFallback.hostWindow === primaryWindow)
        XCTAssertEqual(keyFallback.locationInWindow, fallbackAnchor)
        XCTAssertEqual(headless.recordedPointerRequests.count, 1)

        headless.resetInputRecorder()
        headless.stubbedCurrentEvent = HeadlessInputEvent(
            kind: .rightMouseDown,
            timestamp: 80,
            hostWindow: secondaryWindow,
            clickCount: 1,
            locationInWindow: CGPoint(x: 5, y: 5)
        )
        let otherWindowFallback = try XCTUnwrap(headless.pressEvent(in: primaryWindow, at: fallbackAnchor))
        XCTAssertEqual(otherWindowFallback.kind, .mouseDown)
        XCTAssertTrue(otherWindowFallback.hostWindow === primaryWindow)
        XCTAssertEqual(otherWindowFallback.locationInWindow, fallbackAnchor)
        XCTAssertEqual(headless.recordedPointerRequests.count, 1)
    }

    func testBackingScalesWithShiftedWindowAndViewOrigins() throws {
        for scale in [CGFloat(1), CGFloat(2)] {
            let window = FakeWindow(frame: CGRect(x: 140, y: 210, width: 640, height: 480), windowNumber: Int(scale), backingScaleFactor: scale)
            let container = FakeHost(frame: CGRect(x: 24, y: 36, width: 500, height: 400), window: window)
            let button = FakeHost(frame: CGRect(x: 18, y: 42, width: 120, height: 32), window: window, parent: container)
            let headless = HeadlessApplication()
            let presenter = PortableMenuPresenter(input: headless)
            let localAnchor = CGPoint(x: 15, y: 16)

            XCTAssertTrue(presenter.present(items: ["Reply", "Copy"], for: button, at: localAnchor, triggerID: 1))
            let presentation = try XCTUnwrap(presenter.presentations.last)
            XCTAssertTrue(presentation.window === window)
            XCTAssertEqual(presentation.backingScaleFactor, scale)
            XCTAssertEqual(presentation.windowAnchor, CGPoint(x: 57, y: 94))
            XCTAssertEqual(presentation.screenAnchor, CGPoint(x: 197, y: 304))
            XCTAssertEqual(presentation.event.locationInWindow, CGPoint(x: 57, y: 94))
            XCTAssertEqual(headless.recordedPointerRequests.last?.location, CGPoint(x: 57, y: 94))
            XCTAssertTrue(headless.recordedPostedEvents.isEmpty)
        }
    }

    func testScrolledRowAnchorOffsetCalculation() throws {
        let window = FakeWindow(frame: CGRect(x: 100, y: 50, width: 800, height: 600), windowNumber: 9, backingScaleFactor: 2)
        let scrollView = FakeHost(
            frame: CGRect(x: 20, y: 60, width: 320, height: 400),
            bounds: CGRect(x: 0, y: 240, width: 320, height: 400),
            window: window
        )
        let row = FakeHost(
            frame: CGRect(x: 0, y: 300, width: 320, height: 56),
            window: window,
            parent: scrollView
        )
        let headless = HeadlessApplication()
        let presenter = PortableMenuPresenter(input: headless)
        let rowLocalPoint = CGPoint(x: 44, y: 28)

        XCTAssertTrue(presenter.present(items: ["Forward", "Delete"], for: row, at: rowLocalPoint, triggerID: 7))
        let presentation = try XCTUnwrap(presenter.presentations.first)
        XCTAssertEqual(presentation.windowAnchor, CGPoint(x: 64, y: 148))
        XCTAssertEqual(presentation.screenAnchor, CGPoint(x: 164, y: 198))
        XCTAssertEqual(presentation.event.locationInWindow, CGPoint(x: 64, y: 148))
    }

    func testKeyboardInvocationSynthesizesPointerEventWithoutAccidentalSend() throws {
        let window = FakeWindow(frame: CGRect(x: 30, y: 40, width: 600, height: 500), windowNumber: 5, backingScaleFactor: 2)
        let target = FakeHost(frame: CGRect(x: 50, y: 80, width: 200, height: 40), window: window)
        let headless = HeadlessApplication()
        headless.stubbedCurrentEvent = HeadlessInputEvent(
            kind: .keyDown,
            timestamp: 99,
            hostWindow: window,
            clickCount: 0,
            keyPress: 0x24,
            modifiers: [.control],
            locationInWindow: .zero
        )
        let presenter = PortableMenuPresenter(input: headless)

        XCTAssertTrue(presenter.present(items: ["Schedule", "Send Silently"], for: target, at: CGPoint(x: 100, y: 20), triggerID: 3))
        let presentation = try XCTUnwrap(presenter.presentations.first)
        XCTAssertEqual(presentation.event.kind, .mouseDown)
        XCTAssertEqual(presentation.windowAnchor, CGPoint(x: 150, y: 100))
        XCTAssertEqual(presenter.sendCount, 0)
        XCTAssertEqual(headless.recordedPointerRequests.count, 1)
        XCTAssertTrue(headless.recordedPostedEvents.isEmpty)
    }

    func testEmptyMenuSuppressionAndDetachedTarget() {
        let window = FakeWindow(windowNumber: 6)
        let attachedHost = FakeHost(frame: CGRect(x: 10, y: 10, width: 100, height: 40), window: window)
        let detachedHost = FakeHost(frame: CGRect(x: 10, y: 10, width: 100, height: 40), window: nil)
        let headless = HeadlessApplication()
        let presenter = PortableMenuPresenter(input: headless)

        XCTAssertFalse(presenter.present(items: [], for: attachedHost, at: CGPoint(x: 5, y: 5), triggerID: 1))
        XCTAssertFalse(presenter.present(items: ["Copy"], for: detachedHost, at: CGPoint(x: 5, y: 5), triggerID: 2))
        XCTAssertTrue(presenter.presentations.isEmpty)
        XCTAssertTrue(headless.recordedPointerRequests.isEmpty)
        XCTAssertTrue(headless.recordedPostedEvents.isEmpty)
    }

    func testTriggerCreationFailurePresentsZeroMenusAndPostsZeroEvents() {
        let window = FakeWindow(windowNumber: 8)
        let host = FakeHost(frame: CGRect(x: 12, y: 24, width: 100, height: 30), window: window)
        let headless = HeadlessApplication()
        headless.failsPointerEventCreation = true
        let presenter = PortableMenuPresenter(input: headless)

        XCTAssertFalse(presenter.present(items: ["Edit", "Pin"], for: host, at: CGPoint(x: 20, y: 15), triggerID: 11))
        XCTAssertEqual(headless.recordedPointerRequests.count, 1)
        XCTAssertEqual(headless.recordedPointerRequests[0].location, CGPoint(x: 32, y: 39))
        XCTAssertTrue(headless.recordedPointerRequests[0].window === window)
        XCTAssertTrue(presenter.presentations.isEmpty)
        XCTAssertTrue(headless.recordedPostedEvents.isEmpty)
        XCTAssertEqual(presenter.sendCount, 0)
    }

    func testAtMostOneMenuPerTriggerAndRecorderReset() {
        let window = FakeWindow(windowNumber: 12)
        let host = FakeHost(frame: CGRect(x: 0, y: 0, width: 120, height: 40), window: window)
        let headless = HeadlessApplication()
        let presenter = PortableMenuPresenter(input: headless)

        XCTAssertTrue(presenter.present(items: ["Mute"], for: host, at: CGPoint(x: 10, y: 10), triggerID: 21))
        XCTAssertFalse(presenter.present(items: ["Mute"], for: host, at: CGPoint(x: 10, y: 10), triggerID: 21))
        XCTAssertEqual(presenter.presentations.count, 1)
        XCTAssertEqual(headless.recordedPointerRequests.count, 1)
        XCTAssertEqual(presenter.sendCount, 0)

        let posted = HeadlessInputEvent(kind: .mouseUp, timestamp: 200, hostWindow: window, locationInWindow: CGPoint(x: 10, y: 10))
        headless.postEvent(posted, atStart: true)
        XCTAssertEqual(headless.recordedPostedEvents.count, 1)
        XCTAssertTrue(headless.recordedPostedEvents[0].event === posted)
        XCTAssertTrue(headless.recordedPostedEvents[0].atStart)

        headless.resetInputRecorder()
        XCTAssertTrue(headless.recordedPointerRequests.isEmpty)
        XCTAssertTrue(headless.recordedPostedEvents.isEmpty)
        XCTAssertNil(headless.stubbedCurrentEvent)
        XCTAssertFalse(headless.failsPointerEventCreation)
    }
}
