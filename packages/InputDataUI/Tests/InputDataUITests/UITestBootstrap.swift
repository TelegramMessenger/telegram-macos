#if os(macOS)
@_exported import AppKit
@_exported import LoomAppKit
@_exported import PlatformLoom
@_exported import PlatformMac
private final class KeyWindow: Window { override var isKeyWindow: Bool { true } }
#else
@_exported import LoomSignalBridge
typealias Window = PortableWindow
extension PortableWindow {
    func setContentSize(_ size: CGSize) { setFrame(CGRect(origin: origin, size: size), display: true) }
    func becomeKey() { isKeyWindow = true }
    func resignKey() { isKeyWindow = false }
}
func autoreleasepool<T>(invoking body: () throws -> T) rethrows -> T { try body() }
#endif
@_exported import Colors
@_exported import FoundationUtils
@_exported import LoomCore
@_exported import LoomUI
@_exported import PlatformServices
@_exported import Strings
import InAppSettings; import LoomApp
import TelegramTheme
import ThemeTestSupport
import UITestSupport
import XCTest

extension LoomUIContext {
    #if os(macOS)
    var onLoomView: Self { var context = self; context.platform.directPage = "off"; return context }
    #else
    var onLoomView: Self { self }
    #endif
}

enum UITestBootstrap {
    private static let installed: Void = {
        #if os(macOS)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        TestImages.installSearchAndQuote()
        TestImages.install("Icon_Pip_Close")
        #endif
        TestTheme.scaledOnce
    }()

    static func install() { _ = installed }

    static func pixels(_ width: Int, _ height: Int) -> LoomPixelImage {
        #if os(macOS)
        return NSImage(size: NSSize(width: width, height: height), flipped: false) { PlatformColor.white.nsColor.setFill(); $0.fill(); return true }.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: NSAffineTransform()])!
        #else
        return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: [UInt8](repeating: 255, count: width * height * 4))!
        #endif
    }

    static func event(_ kind: PlatformEventKind, in window: PlatformWindow?, at point: CGPoint = .zero, key: KeyboardKey? = nil, _ text: String = "", _ modifiers: PlatformModifierFlags = []) -> PlatformInputEvent {
        #if os(macOS)
        let flags = NSEvent.ModifierFlags(rawValue: modifiers.rawValue), number = window?.windowNumber ?? 0
        let types: [PlatformEventKind: NSEvent.EventType] = [.rightMouseDown: .rightMouseDown, .mouseMoved: .mouseMoved, .mouseDragged: .leftMouseDragged, .mouseUp: .leftMouseUp]
        let event: NSEvent
        if let key { event = WindowBoundEvent.keyEvent(with: .keyDown, location: point, modifierFlags: flags, timestamp: 0, windowNumber: number, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: key.rawValue)! }
        else { event = WindowBoundEvent.mouseEvent(with: types[kind] ?? .leftMouseDown, location: point, modifierFlags: flags, timestamp: 0, windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        if number <= 0 { (event as? WindowBoundEvent)?.host = window as? NSWindow }
        return event
        #else
        return DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: window, clickCount: 1, characters: text, charactersIgnoringModifiers: text, keyPress: key?.rawValue, modifiers: .holding(modifiers), location: point)
        #endif
    }

    static func mouse(_ kind: PlatformEventKind, at point: CGPoint, in window: Window) { window.mouse(kind, at: point) }

    static func press(_ key: KeyboardKey, _ text: String = "", _ modifiers: PlatformModifierFlags = [], in window: Window) {
        let event = event(.keyDown, in: window, key: key, text, modifiers)
        #if os(macOS)
        if window.windowNumber > 0 { NSApp.sendEvent(event.native()!); return }
        #endif
        window.sendEvent(event)
    }

    static func copy(in window: Window) {
        #if os(macOS)
        window.copyFromFirstResponder(window)
        #else
        press(.C, "c", .command, in: window)
        #endif
    }

    static func window(_ width: CGFloat, _ height: CGFloat, x: CGFloat = 0, titled: Bool = false, key: Bool = false) -> Window {
        #if os(macOS)
        let rect = NSRect(x: x, y: 0, width: width, height: height), style: NSWindow.StyleMask = titled ? .titled : .borderless
        let window = key ? KeyWindow(contentRect: rect, styleMask: style, backing: .buffered, defer: false) : Window(contentRect: rect, styleMask: style, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        #else
        let window = Window(size: CGSize(width: width, height: height)); window.origin.x = x
        #endif
        return window
    }
}

extension LoomPageView {
    private var parts: [(text: String, press: () -> Bool)] {
        updateNow()
        #if os(macOS)
        func nodes(_ children: [Any]?) -> [NSAccessibilityElement] { (children ?? []).compactMap { $0 as? NSAccessibilityElement }.flatMap { [$0] + nodes($0.accessibilityChildren()) } }
        return nodes(accessibilityChildren()).map { node in (node.accessibilityValue() as? String ?? node.accessibilityLabel() ?? "", node.accessibilityPerformPress) }
        #else
        guard let view = self as? LoomView else { return [] }
        return view.elements(where: { $0.kind == .text && !$0.style.text.isEmpty }).map { part in (part.style.text, { part.style.onTap.map { view.runtime.perform(action: $0, on: part) } != nil }) }
        #endif
    }
    var shownTexts: [String] { parts.map(\.text) }
    func press(_ text: String) -> Bool { parts.first { $0.text == text }?.press() == true }
}

extension XCTestCase {
    func wait(_ timeout: TimeInterval = 5, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }
}

enum LoomTestFixtures {
    static var packages: URL {
        var path = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { path.deleteLastPathComponent() }
        return path
    }
    static func bundle(at url: URL, id: String, binary: Data, source: String? = nil) throws -> Bundle {
        let resources = url.appendingPathComponent("Contents/Resources/Loom")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "test.loom.\(UUID().uuidString)", "CFBundlePackageType": "BNDL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: url.appendingPathComponent("Contents/Info.plist"))
        try binary.write(to: resources.appendingPathComponent("\(id).loomb"))
        if let source { try Data(source.utf8).write(to: resources.appendingPathComponent("\(id).loom")) }
        return try XCTUnwrap(Bundle(url: url))
    }
}
