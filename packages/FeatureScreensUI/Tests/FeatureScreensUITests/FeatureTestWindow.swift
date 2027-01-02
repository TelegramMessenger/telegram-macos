import Foundation
import InputDataUI; import LoomApp
import PlatformServices
#if os(macOS)
import AppKit
import LoomAppKit

final class FeatureTestWindow: Window {
    var pointer = CGPoint.zero, key = true
    override var isKeyWindow: Bool { key }
    override var mouseLocationOutsideOfEventStream: CGPoint { pointer }

    init(_ size: CGSize) {
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
    }

    func loseKey() {
        key = false
        NotificationCenter.default.post(name: Window.didResignKeyNotification, object: self)
    }

    func send(_ kind: PlatformEventKind, at point: CGPoint) {
        let types: [PlatformEventKind: NSEvent.EventType] = [.mouseDown: .leftMouseDown, .mouseDragged: .leftMouseDragged, .mouseUp: .leftMouseUp]
        let place = CGPoint(x: point.x, y: frame.height - point.y)
        sendEvent(NSEvent.mouseEvent(with: types[kind]!, location: place, modifierFlags: [], timestamp: 0, windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
    }

    func click(_ view: NSView, at point: CGPoint, count: Int) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            sendEvent(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1)!)
        }
    }
}

final class TestMapSurface: LoomHostView {
    override func mouseDown(with _: NSEvent) {}
    override func mouseDragged(with _: NSEvent) {}
    override func mouseUp(with _: NSEvent) {}
}
#else
import LoomSignalBridge
import LoomUI

final class FeatureTestWindow: PortableWindow {
    var pointer: CGPoint {
        get { mouseLocationOutsideOfEventStream }
        set { mouseLocationOutsideOfEventStream = newValue }
    }

    init(_ size: CGSize) { super.init(size: size) }

    func loseKey() { isKeyWindow = false }

    func send(_ kind: PlatformEventKind, at point: CGPoint) {
        sendEvent(DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: self, clickCount: 1, location: point))
    }

    func click(_ view: LoomHostView, at point: CGPoint, count: Int) {
        (view as? any LoomPageView)?.updateNow()
        let place = view.convert(point, to: nil), hit = host(at: place)
        for kind in [PlatformEventKind.mouseDown, .mouseUp] {
            guard let event = DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: self, clickCount: count, location: place).loomEvent else { continue }
            if !send(event) { (hit as? LoomHostView)?.deliver(event) }
        }
    }
}

final class TestMapSurface: LoomHostView {
    override func deliver(_ event: LoomInputEvent) {}
}

func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }
#endif
