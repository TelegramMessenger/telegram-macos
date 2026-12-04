import Cocoa
import TGUIKit
import XCTest

private final class CropWindow: NSWindow {
    var pointer = NSPoint.zero
    override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
}

final class AvatarCropTests: XCTestCase {
    func testSquareCropSurvivesDraggingAndDoubleClick() throws {
        let bounds = NSRect(x: 0, y: 0, width: 600, height: 300)
        let window = CropWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        let view = SelectionRectView(frame: bounds)
        view.isCircleCap = true
        window.contentView = view

        func send(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat, clicks: Int = 1) throws {
            window.pointer = view.convert(NSPoint(x: x, y: y), to: nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: window.pointer, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            case .leftMouseUp: view.mouseUp(with: event)
            default: XCTFail("Unexpected mouse event")
            }
        }

        view.applyRect(NSRect(x: 180, y: 30, width: 200, height: 200), force: true, dimensions: .square)
        try send(.leftMouseDown, x: 378, y: 228)
        try send(.leftMouseDragged, x: 480, y: 60)
        try send(.leftMouseUp, x: 480, y: 60)
        XCTAssertEqual(view.selectedRect, NSRect(x: 180, y: 30, width: 270, height: 270))
        try send(.leftMouseDown, x: 300, y: 120)
        try send(.leftMouseDragged, x: 550, y: 140)
        try send(.leftMouseUp, x: 550, y: 140)
        XCTAssertEqual(view.selectedRect, NSRect(x: 330, y: 30, width: 270, height: 270))
        try send(.leftMouseDown, x: 460, y: 140, clicks: 2)
        try send(.leftMouseUp, x: 460, y: 140, clicks: 2)
        XCTAssertEqual(view.selectedRect, NSRect(x: 150, y: 0, width: 300, height: 300))
        XCTAssertEqual(view.dimensions, .square)

        view.isCircleCap = false
        let freeCrop = NSRect(x: 60, y: 30, width: 48, height: 120)
        view.applyRect(freeCrop, dimensions: .none)
        XCTAssertEqual(view.selectedRect, freeCrop)
    }
}
