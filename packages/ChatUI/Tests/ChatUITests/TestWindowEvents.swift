import Foundation
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import XCTest
#if canImport(AppKit)
import LoomAppKit
#endif

extension TestWindow {
    static func hosting(_ view: LoomPlatformView) -> TestWindow {
        let window = UITestBootstrap.pointerWindow(size: view.bounds.size)
        window.show(view)
        return window
    }

    static func focused(_ frame: CGRect) -> TestWindow {
        #if canImport(AppKit)
        final class FocusedWindow: Window {
            override var isKeyWindow: Bool { isVisible }
        }
        let window = FocusedWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window._canBecomeKey = true
        #else
        let window = PortableWindow(size: frame.size)
        #endif
        window.makeKeyAndOrderFront(nil)
        return window
    }

    func show(_ view: LoomPlatformView) {
        #if canImport(AppKit)
        contentView = view
        #else
        root.addSubview(view)
        #endif
    }

    func click(_ view: LoomPlatformView, at point: CGPoint, clicks: Int = 1) {
        #if canImport(AppKit)
        let place = view.convert(point, to: nil)
        (self as? PointerWindow)?.pointer = place
        view.mouseDown(with: mouseEvent(.mouseDown, at: place, clicks: clicks).native()!)
        view.mouseUp(with: mouseEvent(.mouseUp, at: place, clicks: clicks).native()!)
        #else
        XCTAssertEqual(clicks, 1, "a view without LoomDesktop knows no double click")
        if let view = view as? LoomView { view.click(at: point); return }
        for kind in [PlatformEventKind.mouseDown, .mouseUp] { mouse(kind, at: view.convert(point, to: nil), clicks: clicks) }
        #endif
    }

    func announceKey(_ isKey: Bool) {
        NotificationCenter.default.post(name: isKey ? LoomPlatformWindow.didBecomeKeyNotification : LoomPlatformWindow.didResignKeyNotification, object: self)
    }
}

extension LoomView {
    /// The views of a LoomView that are not its own drawing: off the Mac the portable view keeps its layers in one `LoomLayerView` of its own.
    var nativeSubviews: [LoomPlatformView] { subviews.filter { String(describing: type(of: $0)) != "LoomLayerView" } }

    func pressForScreenReader(_ label: String? = nil, isFirst: Bool = false) throws {
        #if canImport(AppKit)
        let elements = accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement } ?? []
        let button = try XCTUnwrap(elements.first { $0.accessibilityRole() == .button && (label == nil || $0.accessibilityLabel() == label) })
        if isFirst { XCTAssertTrue(elements.first === button) }
        XCTAssertTrue(button.accessibilityPerformPress())
        #else
        updateNow()  // the screen reader asks the document as it is, so a change still waiting is applied first
        var elements: [Element] = [runtime.root]
        runtime.root.forEachDescendant { elements.append($0) }
        func pressable(_ element: Element) -> Bool {
            (label == nil || element.style.accessibilityLabel == label) && !element.isInactiveAlternative
                && !sequence(first: element, next: \.parent).contains { $0.style.hidden || $0.style.disabled }
        }
        // as the screen reader's own rule: a named button, or else an element that takes a tap and has no other role
        let found = try XCTUnwrap(elements.first { $0.style.accessibilityRole == "button" && pressable($0) }
            ?? elements.first { $0.style.accessibilityRole.isEmpty && $0.style.onTap != nil && pressable($0) })
        if let press = found.style.onAccessibilityPress { runtime.perform(action: press, on: found, arguments: []); return }
        let frame = rect(of: found)
        XCTAssertTrue(click(at: CGPoint(x: frame.midX, y: frame.midY)))
        #endif
    }
}

enum TestWheel {
    static func event(_ delta: CGFloat = 0, x: CGFloat = 0, phase: PlatformScrollPhase = .none, momentum: PlatformScrollPhase = .none, timestamp: TimeInterval = PlatformClock.now) -> PlatformInputEvent {
        #if canImport(AppKit)
        let phases: [PlatformScrollPhase: Int64] = [.began: 1, .active: 2, .ended: 4, .cancelled: 8]
        let momentums: [PlatformScrollPhase: Int64] = [.began: 1, .active: 2, .ended: 3]
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(delta), wheel2: Int32(x), wheel3: 0)!
        event.timestamp = CGEventTimestamp(timestamp * 1_000_000_000)
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phases[phase] ?? 0)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentums[momentum] ?? 0)
        return NSEvent(cgEvent: event)!
        #else
        return DesktopInputEvent(typeMask: PlatformEventKind.scroll.mask, kind: .scroll, timestamp: timestamp, scrollingDeltaX: x, scrollingDeltaY: delta, hasPreciseScrollingDeltas: true, location: .zero, scrollPhase: phase, momentumScrollPhase: momentum)
        #endif
    }
}
