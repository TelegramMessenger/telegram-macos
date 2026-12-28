import AppKit
import XCTest
import LoomCore
import LoomUI

extension WindowTestCase {
    func assertPressedViewReleased(file: StaticString = #filePath, line: UInt = #line, makeView: () throws -> LoomView) throws {
        weak var weakView: LoomView?
        try autoreleasepool {
            let view = try makeView()
            let button = try firstElement(view, .button, file: file, line: line)
            view.mouseMoved(with: mouse(.mouseMoved, at: button, in: view))
            view.mouseDown(with: mouse(.leftMouseDown, at: button, in: view))
            weakView = view
            closeTestWindows(detach: true)
        }
        let deadline = Date().addingTimeInterval(5)
        while weakView != nil && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(weakView, file: file, line: line)
    }

    func mountWindow(_ view: LoomView, titled: Bool = false) {
        windows.append(makeTestWindow(showing: view, titled: titled))
    }

    func mountTitled(_ view: LoomView) -> LoomView {
        mountWindow(view, titled: true)
        view.updateNow()
        return view
    }
}

func makeTestPlatformView(wantsLayer: Bool = false) -> NSView {
    let view = NSView()
    if wantsLayer { view.wantsLayer = true }
    return view
}

func mouse(_ type: NSEvent.EventType, location: CGPoint, windowNumber: Int, clicks: Int = 1, pressure: Float = 1) -> NSEvent? {
    NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0,
                       windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: pressure)
}

func mouse(_ type: NSEvent.EventType, at element: Element, in view: LoomView, dx: CGFloat = 0, clicks: Int = 1) -> NSEvent {
    let rect = view.rect(of: element)
    let point = view.convert(CGPoint(x: rect.midX + dx, y: rect.midY), to: nil)
    return mouse(type, location: point, windowNumber: view.window!.windowNumber, clicks: clicks)!
}

func sendMouse(_ type: NSEvent.EventType, _ view: LoomView, _ element: Element, x: CGFloat, clicks: Int = 1) {
    let rect = view.rect(of: element)
    sendMouse(type, CGPoint(x: rect.minX + x, y: rect.midY), in: view, clicks: clicks)
}

func sendMouse(_ type: NSEvent.EventType, _ point: CGPoint, in view: LoomView, clicks: Int = 1) {
    let event = mouse(type, location: view.convert(point, to: nil), windowNumber: view.window!.windowNumber, clicks: clicks)!
    switch type {
    case .leftMouseDown: view.mouseDown(with: event)
    case .leftMouseDragged: view.mouseDragged(with: event)
    case .mouseMoved: view.mouseMoved(with: event)
    case .leftMouseUp: view.mouseUp(with: event)
    default: break
    }
}

func sendClick(_ view: LoomView, _ p: CGPoint) {
    let flipped = view.isFlipped ? p : CGPoint(x: p.x, y: view.bounds.height - p.y)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let e = mouse(type, location: view.convert(flipped, to: nil), windowNumber: view.window?.windowNumber ?? 0)!
        if type == .leftMouseDown { view.mouseDown(with: e) } else { view.mouseUp(with: e) }
    }
}

func sendScrollWheel(_ view: LoomView, dx: Int32, dy: Int32 = 0, phase: Int64) {
    let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)!
    cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(dy))
    cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(dx))
    cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
    view.scrollWheel(with: NSEvent(cgEvent: cg)!, at: CGPoint(x: 50, y: 30))
}
