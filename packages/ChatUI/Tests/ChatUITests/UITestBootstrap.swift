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
@_exported import TelegramTheme
@_exported import TelegramUtils
@_exported import UITestSupport
@_exported import XCTest
import InstantPageRendering
import TelegramContext
import ThemeTestSupport
@testable import ChatUI
import HostedRows
import InAppSettings
@testable import InputDataUI
@testable import LockdownMode

enum UITestBootstrap {
    static func window(size: CGSize = .zero, deferred: Bool = true) -> TestWindow { .make(size, deferred: deferred) }
    static func environment(_ theme: LoomTheme = .light, direct: Bool = false) -> LoomUIEnvironment {
        var context = LoomUIContext(theme: theme, localize: { $0 })
        #if os(macOS)
        context.platform.directPage = direct ? nil : "chat.screen"
        #endif
        return LoomUIEnvironment { context }
    }

    static func historyList(_ context: MediaModeTestContext, size: CGSize, rows: [HostedRowItem] = []) throws -> (list: ChatLoomHistoryList, window: TestWindow) {
        let list = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: environment(), frame: CGRect(origin: .zero, size: size), bubbleShape: .direct))
        let window = self.window(size: size, deferred: false)
        window.mount(list.root)
        if !rows.isEmpty {
            list.set(newestFirst: rows, animated: false, drawnWidth: .init(points: size.width, epoch: 1, isSettled: true))
        }
        return (list, window)
    }

    static func historyHost(_ context: any AccountContextProtocol, in window: TestWindow, size: CGSize, direct: Bool = false) throws -> (model: ChatLoomHistoryModel, host: ChatLoomHistoryListHost) {
        let model = ChatLoomHistoryModel(frame: CGRect(origin: .zero, size: size))
        let host = try XCTUnwrap(ChatLoomHistoryListHost(model: model, context: context, environment: environment(direct: direct), bubbleShape: .direct))
        window.mount(model.container)
        return (model, host)
    }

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
        #endif
        LoomController.onReady = { $0.ready.set(.single(true)) }
        LoomController.onKeyWindowChange = { $0.isKeyWindow.set(.single($1)) }
        ChatUIHooks.install()
        InputDataUIHooks.install(mainWindow: { inputWindow })
        TestImages.installSearchAndQuote()
        TestTheme.scaledOnce
    }()

    static func page() -> LoomScreenController {
        install()
        return try! LoomScreenController(.binary(Document(nodes: [Node(kind: .group)]).encoded()), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
    }

    static func install() { _ = installed }
}

extension ChatLoomHistoryList { var view: LoomView { root as! LoomView } }

extension XCTestCase {
    func saveEffects() {
        var mode = LiteMode.standart
        mode.enabled = true
        LiteMode.current = { (mode, 100) }
        addTeardownBlock { LiteMode.current = { (.standart, 100) } }
    }
}
