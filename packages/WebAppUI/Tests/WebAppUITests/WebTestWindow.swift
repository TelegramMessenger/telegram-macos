#if canImport(AppKit)
@testable import LoomAppKit
#else
import LoomSignalBridge
#endif
import Foundation
import LoomUI
import Strings
import PlatformServices
import XCTest

#if canImport(AppKit)
typealias TestWindow = Window

extension Window {
    static func make(_ size: CGSize) -> Window {
        let window = Window(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    func press(at point: CGPoint) throws {
        sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
    }

    func pressEscape() throws -> KeyHandlerResult {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: KeyboardKey.Escape.rawValue))
        return routeKeyDown(event, isKeyWindow: { true })
    }

    func makeInvisible() { alphaValue = 0 }
}

final class FrontTestWindow: Window {
    static let places = [(isKey: false, isMain: false), (true, false), (false, true)]
    private var isKey = false, isMain = false
    override var isVisible: Bool { true }
    override var isKeyWindow: Bool { isKey }
    override var isMainWindow: Bool { isMain }

    static func make() -> FrontTestWindow {
        let window = FrontTestWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    func take(isKey: Bool, isMain: Bool) { (self.isKey, self.isMain) = (isKey, isMain) }
}
#else
typealias TestWindow = PortableWindow

extension PortableWindow {
    static func make(_ size: CGSize) -> PortableWindow { PortableWindow(size: size) }

    func press(at point: CGPoint) throws {
        sendEvent(DesktopInputEvent(typeMask: PlatformEventKind.mouseDown.mask, kind: .mouseDown, hostWindow: self, clickCount: 1, location: point))
    }

    func pressEscape() throws -> KeyHandlerResult {
        let event = DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: self, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", keyPress: KeyboardKey.Escape.rawValue, location: .zero)
        return router.key(try XCTUnwrap(event.loomEvent), isKeyWindow: { true }) ?? .invokeNext
    }

    func makeInvisible() {}
}

final class FrontTestWindow: PortableWindow {
    static let places = [(isKey: false, isMain: false), (true, true)]

    static func make() -> FrontTestWindow {
        let window = FrontTestWindow(size: .zero)
        window.isKeyWindow = false
        return window
    }

    func take(isKey: Bool, isMain: Bool) { isKeyWindow = isKey }
}
#endif
