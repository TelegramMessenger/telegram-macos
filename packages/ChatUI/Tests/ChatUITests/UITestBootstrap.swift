#if canImport(AppKit)
import CoreAudio
import LoomAppKit
#else
import LoomNavigation
#endif
@_exported import ChatHistoryModel
@_exported import ChatModeTypes
@_exported import Colors
@_exported import Foundation
@_exported import FoundationUtils
@_exported import InlineStickerLayer
@_exported import InputView
@_exported import LoomCore
@_exported import LoomSignalBridge
@_exported import LoomUI
@_exported import PlatformServices
@_exported import Postbox
@_exported import TelegramTheme
@_exported import TelegramUtils
@_exported import UITestSupport
@_exported import XCTest
import InstantPageRendering
import ThemeTestSupport
import ChatUI
import InAppSettings
@testable import InputDataUI
@testable import LockdownMode

enum UITestBootstrap {
    static func window(size: CGSize = .zero, deferred: Bool = true) -> TestWindow { .make(size, deferred: deferred) }
    static func pointerWindow(size: CGSize) -> TestWindow { .make(size, titled: true) }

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

    static func key(_ code: UInt16, _ modifiers: PlatformModifierFlags, characters: String = "\r", isDown: Bool = true, in window: TestWindow? = nil) -> PlatformInputEvent {
        #if canImport(AppKit)
        let event = WindowBoundEvent.keyEvent(with: isDown ? .keyDown : .keyUp, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: modifiers.rawValue), timestamp: 0, windowNumber: window?.windowNumber ?? 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        (event as? WindowBoundEvent)?.host = window; return event
        #else
        let kind = isDown ? PlatformEventKind.keyDown : .keyUp
        return DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: window, characters: characters, charactersIgnoringModifiers: characters, keyPress: code, modifiers: .holding(modifiers), location: .zero)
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
        TestText.installMeasurement()
        LoomNavigation.LoomHostMotion.onNeedsFrame = { needsFrame = true }
        XCTestObservationCenter.shared.addTestObserver(FrameRequests())
        #endif
        LoomController.onReady = { $0.ready.set(.single(true)) }
        LoomController.onKeyWindowChange = { $0.isKeyWindow.set(.single($1)) }
        ChatUIHooks.install()
        InputDataUIHooks.install(mainWindow: { inputWindow })
        TestImages.installSearchAndQuote()
        TestTheme.scaledOnce
    }()

    #if !canImport(AppKit)
    static var needsFrame = false

    private final class FrameRequests: NSObject, XCTestObservation {
        func testCaseDidFinish(_ testCase: XCTestCase) { needsFrame = false }
    }
    #endif

    static func page() -> LoomScreenController {
        install()
        return try! LoomScreenController(.binary(Document(nodes: [Node(kind: .group)]).encoded()), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
    }

    static func install() { _ = installed }
}

extension XCTestCase {
    func saveEffects() {
        var mode = LiteMode.standart
        mode.enabled = true
        LiteMode.current = { (mode, 100) }
        addTeardownBlock { LiteMode.current = { (.standart, 100) } }
    }
}
