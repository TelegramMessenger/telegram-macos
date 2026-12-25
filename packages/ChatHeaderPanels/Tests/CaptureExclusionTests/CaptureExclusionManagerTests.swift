import CaptureExclusion
import Dispatch
import Foundation
import PlatformServices
import XCTest

final class CaptureExclusionManagerTests: XCTestCase {
    private final class Window: NSObject, PlatformWindow {
        var frame = CGRect(x: 10, y: 20, width: 360, height: 240)
        var updates: [CGRect?] = []
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { updates.append(rect); return true }
        func resize(to height: CGFloat) {
            frame.size.height = height
            NotificationCenter.default.post(name: Platform.current.application.notification(.windowDidResize), object: self)
        }

        let isKeyWindow = true, canBecomeKey = true, isExposed = true
        let windowNumber = 1, backingScaleFactor: CGFloat = 2
        let visibleScreenFrame: CGRect? = nil
        let contentHost: PlatformHost? = nil
        let pointerLocation: CGPoint = .zero
        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func convertToScreen(_ rect: CGRect) -> CGRect { rect }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
        func host(at point: CGPoint) -> PlatformHost? { nil }
    }

    private final class Host: PlatformHost {
        var frame = CGRect(x: 12.5, y: 8, width: 70, height: 24)
        var hostWindow: PlatformWindow?
        var parentHost: PlatformHost?
        var offset = CGPoint(x: 32, y: 16)
        var changed: (() -> Void)?
        init(_ window: Window? = nil) {
            hostWindow = window
            if window != nil { parentHost = Host() }
        }

        func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect {
            XCTAssertNil(target)
            return rect.offsetBy(dx: offset.x, dy: offset.y)
        }

        func observeLayout(_ changed: @escaping () -> Void) -> PlatformObservation {
            self.changed = changed
            return PlatformBlockObservation { [weak self] in self?.changed = nil }
        }

        let bounds = CGRect.zero, exposedBounds = CGRect.zero
        let isConcealed = false, isFlipped = false
        let subhosts: [PlatformHost] = []
        var alphaValue: CGFloat = 1
        var isHidden = false
        func isWithin(_ ancestor: PlatformHost) -> Bool { false }
        func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint { point }
        func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint { point }
        func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect { rect }
        func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?) {}
        func removeFromSuperview() {}
        func deliver(_ event: PlatformInputEvent) {}
    }

    private let manager = CaptureExclusionManager()

    private func region(_ y: CGFloat, x: CGFloat = 44.5, width: CGFloat = 70) -> CGRect {
        CGRect(x: x, y: y, width: width, height: 24)
    }

    private func flushUpdates() {
        let applied = expectation(description: "Capture updates reached the window")
        DispatchQueue.main.async { applied.fulfill() }
        wait(for: [applied], timeout: 2)
    }

    func testResizeWithFixedChildAndTemporaryDetachment() throws {
        let window = Window(), other = Window(), view = Host(window)
        let token = manager.addExclusion(for: window, view: view)
        let parent = try XCTUnwrap(view.parentHost as? Host)
        other.resize(to: 280)
        window.resize(to: 280)
        view.hostWindow = nil
        window.resize(to: 300)
        view.hostWindow = other
        window.resize(to: 310)
        view.hostWindow = window
        parent.offset.y = 26
        view.changed?()
        XCTAssertTrue(window.updates.isEmpty)
        flushUpdates()
        XCTAssertEqual(window.updates, [region(192), region(232), region(252)])
        XCTAssertTrue(other.updates.isEmpty)
        manager.removeExclusion(token, for: window)
        XCTAssertNil(view.changed)
    }

    func testOneResizePerWindowAndNoCallbackFromRemovedRegistration() throws {
        let window = Window(), left = Host(window), right = Host(window)
        right.frame.origin.x = 112.5
        let first = manager.addExclusion(for: window, view: left)
        let second = manager.addExclusion(for: window, view: right)
        let delayed = try XCTUnwrap(left.changed)
        window.resize(to: 280)
        manager.removeExclusion(first, for: window)
        delayed()
        window.resize(to: 300)
        manager.removeExclusion(second, for: window)
        flushUpdates()
        XCTAssertEqual(window.updates, [region(192), region(192, width: 170), region(232, width: 170),
                                        region(232, x: 144.5), region(252, x: 144.5), nil])
        XCTAssertNil(left.changed)
        XCTAssertNil(right.changed)
    }

    func testRegistrationBeforeAttachmentAndCleanupOnReusedWindow() {
        let window = Window(), other = Window(), view = Host(window)
        view.hostWindow = nil
        let token = manager.addExclusion(for: window, view: view)
        view.hostWindow = window
        manager.removeExclusion(token, for: other)
        window.resize(to: 280)
        manager.cleanup()
        XCTAssertNil(view.changed)
        _ = manager.addExclusion(for: window, view: view)
        window.resize(to: 300)
        manager.cleanup()
        manager.cleanup()
        flushUpdates()
        XCTAssertEqual(window.updates, [region(232), nil, region(232), region(252), nil])
        XCTAssertTrue(other.updates.isEmpty)
        XCTAssertNil(view.changed)
    }
}
