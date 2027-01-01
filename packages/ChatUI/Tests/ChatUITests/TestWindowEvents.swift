import Foundation
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import XCTest
#if canImport(AppKit)
import LoomAppKit
extension LoomDocumentTextInput { func performCommand(_ name: String) -> Bool { performCommand(Selector(name), sender: nil) } }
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

    func press(_ view: LoomPlatformView, at point: CGPoint, for seconds: TimeInterval) {
        #if canImport(AppKit)
        let place = view.convert(point, to: nil)
        view.mouseDown(with: mouseEvent(.mouseDown, at: place).native()!)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
        view.mouseUp(with: mouseEvent(.mouseUp, at: place).native()!)
        #else
        mouse(.mouseDown, at: view.convert(point, to: nil))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
        mouse(.mouseUp, at: view.convert(point, to: nil))
        #endif
    }

    func announceKey(_ isKey: Bool) {
        NotificationCenter.default.post(name: isKey ? LoomPlatformWindow.didBecomeKeyNotification : LoomPlatformWindow.didResignKeyNotification, object: self)
    }
}

extension LoomView {
    var nativeSubviews: [LoomPlatformView] { subviews.filter { String(describing: type(of: $0)) != "LoomLayerView" } }
}

extension LoomPageView {
    func pressForScreenReader(_ label: String? = nil, isFirst: Bool = false) throws {
        #if canImport(AppKit)
        let elements = accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement } ?? []
        let button = try XCTUnwrap(elements.first { $0.accessibilityRole() == .button && (label == nil || $0.accessibilityLabel() == label) })
        if isFirst { XCTAssertTrue(elements.first === button) }
        XCTAssertTrue(button.accessibilityPerformPress())
        #else
        updateNow()
        let view = try XCTUnwrap(self as? LoomView)
        var elements: [Element] = [view.runtime.root]
        view.runtime.root.forEachDescendant { elements.append($0) }
        func pressable(_ element: Element) -> Bool {
            (label == nil || element.style.accessibilityLabel == label) && !element.isInactiveAlternative
                && !sequence(first: element, next: \.parent).contains { $0.style.hidden || $0.style.disabled }
        }
        let found = try XCTUnwrap(elements.first { $0.style.accessibilityRole == "button" && pressable($0) }
            ?? elements.first { $0.style.accessibilityRole.isEmpty && $0.style.onTap != nil && pressable($0) })
        if let press = found.style.onAccessibilityPress { view.runtime.perform(action: press, on: found, arguments: []); return }
        let frame = view.rect(of: found)
        XCTAssertTrue(view.click(at: CGPoint(x: frame.midX, y: frame.midY)))
        #endif
    }
}
