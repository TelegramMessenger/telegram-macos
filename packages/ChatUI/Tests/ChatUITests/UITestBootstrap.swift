#if canImport(AppKit)
import CoreAudio
import LoomAppKit
#else
import LoomNavigation
import ThemeTestSupport
import XCTest
#endif
import Foundation
import InstantPageRendering
import LoomSignalBridge; import FoundationUtils; import Colors
import LoomCore
import LoomUI
import PlatformServices
import ColorPalette
import ThemeSettings
import TelegramTheme
import ChatHistoryModel
import ChatUI
@testable import InputDataUI
@testable import LockdownMode

#if canImport(AppKit)
typealias TestWindow = Window
#else
typealias TestWindow = PortableWindow
#endif

#if canImport(AppKit)
final class PointerWindow: Window {
    var pointer = CGPoint.zero
    override var mouseLocationOutsideOfEventStream: CGPoint { pointer }
}
#endif

extension TestWindow {
    func mouseEvent(_ kind: PlatformEventKind, at point: CGPoint, clicks: Int = 1, modifiers: PlatformModifierFlags = []) -> PlatformInputEvent {
        #if canImport(AppKit)
        let type = NSEvent.EventType(rawValue: UInt(kind.mask.trailingZeroBitCount))!
        return NSEvent.mouseEvent(with: type, location: point, modifierFlags: NSEvent.ModifierFlags(rawValue: modifiers.rawValue), timestamp: 0, windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        #else
        return DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: self, clickCount: clicks, modifiers: UITestBootstrap.desktopModifiers(modifiers), location: point)
        #endif
    }

    func mouse(_ kind: PlatformEventKind, at point: CGPoint, clicks: Int = 1, modifiers: PlatformModifierFlags = []) {
        let event = mouseEvent(kind, at: point, clicks: clicks, modifiers: modifiers)
        #if canImport(AppKit)
        (self as? PointerWindow)?.pointer = point
        sendEvent(event.native()!)
        #else
        sendEvent(event)
        #endif
    }
}

enum UITestBootstrap {
    static func window(size: CGSize = .zero, deferred: Bool = true) -> TestWindow {
        #if canImport(AppKit)
        let window = Window(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: deferred)
        window.isReleasedWhenClosed = false
        return window
        #else
        return PortableWindow(size: size)
        #endif
    }

    static func keyWindow(size: CGSize) -> TestWindow {
        #if canImport(AppKit)
        final class KeyWindow: Window {
            override var isKeyWindow: Bool { true }
        }
        let window = KeyWindow(contentRect: CGRect(origin: CGPoint(x: 40, y: 40), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        #else
        let window = PortableWindow(size: size)
        window.makeKeyAndOrderFront(nil)
        #endif
        return window
    }

    static func pointerWindow(size: CGSize) -> TestWindow {
        #if canImport(AppKit)
        let window = PointerWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
        #else
        // A press on a window that is not the key window is dropped off the Mac, as the first click of a person only activates it: these tests send a person's press.
        let window = PortableWindow(size: size)
        window.makeKeyAndOrderFront(nil)
        return window
        #endif
    }

    #if !canImport(AppKit)
    static func desktopModifiers(_ modifiers: PlatformModifierFlags) -> DesktopKeyModifiers {
        DesktopKeyModifiers([DesktopKeyModifiers.shift, .control, .alt, .meta].filter { modifiers.isSuperset(of: $0.platformFlags) })
    }
    #endif

    static func key(_ code: UInt16, _ modifiers: PlatformModifierFlags, characters: String = "\r", isDown: Bool = true, in window: TestWindow? = nil) -> PlatformInputEvent {
        #if canImport(AppKit)
        return NSEvent.keyEvent(with: isDown ? .keyDown : .keyUp, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: modifiers.rawValue), timestamp: 0, windowNumber: window?.windowNumber ?? 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        #else
        let kind = isDown ? PlatformEventKind.keyDown : .keyUp
        return DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: window, characters: characters, charactersIgnoringModifiers: characters, keyPress: code, modifiers: desktopModifiers(modifiers), location: .zero)
        #endif
    }

    private static let inputWindow = window()

    static let silenced: Bool = {
        #if canImport(CoreAudio)
        var isAudible: UInt32 = 0
        var property = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessIsAudible, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, UInt32(MemoryLayout<UInt32>.size), &isAudible) == noErr
        #else
        return true
        #endif
    }()

    private static let installed: Void = {
        precondition(silenced, "the tests would play sounds")
        LockdownMode.defaults = UserDefaults(suiteName: "ChatUITests.lockdown") ?? .standard
        LockdownMode.defaults.removePersistentDomain(forName: "ChatUITests.lockdown")
        #if canImport(AppKit)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        #else
        LoomPictureBackends.current = BlankInkBackend()
        Hosts.prepare()
        installTextQueries()
        LoomNavigation.LoomHostMotion.onNeedsFrame = { needsFrame = true }
        XCTestObservationCenter.shared.addTestObserver(FrameRequests())
        #endif
        System.updateScaleFactor(2)
        System.liquidGlass = false
        LoomController.onReady = { $0.ready.set(.single(true)) }
        LoomController.onKeyWindowChange = { $0.isKeyWindow.set(.single($1)) }
        ChatUIHooks.install(.placeholder)
        ChatHistoryModelHooks.install(.placeholder)
        if InputDataUIHooks.current == nil {
            InputDataUIHooks.install(.init(mainWindow: { inputWindow }))
        }
        for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode"] {
            TestImages.install(name)
        }
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { TestImages.icon($0) },
            icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { theme }))
        InstantPageRenderHooks.install(InstantPageRenderHooks(renderMath: { _, _, _, _, _ in
            let size = CGSize(width: 20, height: 16)
            var drawing = LoomPictureDrawing(size: size)
            drawing.fill(drawing.bounds, .black)
            return InstantPageMathRenderResult(image: LoomImage(drawing.image()!, size: size), size: size, width: size.width, ascent: 12, descent: 4)
        }))
        let telegramTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(telegramTheme, window: nil, animated: false)
    }()

    #if !canImport(AppKit)
    static var needsFrame = false

    private final class FrameRequests: NSObject, XCTestObservation {
        func testCaseDidFinish(_ testCase: XCTestCase) { needsFrame = false }
    }

    private static func installTextQueries() {
        guard let texts = LoomUIContext(theme: .light, localize: { $0 }).makeEnvironment() as? LoomSpanTextLayout else { preconditionFailure("The tests can't measure text") }
        for name in ["text.measure", "text.size"] {
            LoomStandardLibrary.environmentQueries[name] = { arguments, environment in
                LoomTextMeasure.hostMeasurement(name, arguments, layout: environment as? LoomSpanTextLayout ?? texts) ?? .null
            }
        }
    }
    #endif

    static func page() -> LoomScreenController {
        install()
        return try! LoomScreenController(.binary(Document(nodes: [Node(kind: .group)]).encoded()), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
    }

    static func install() {
        _ = installed
    }
}
