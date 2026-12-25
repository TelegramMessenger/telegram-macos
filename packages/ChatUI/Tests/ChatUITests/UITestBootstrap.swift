#if canImport(AppKit)
import CoreAudio
import LoomAppKit
#endif
import Foundation
import InstantPageRendering
import LoomSignalBridge; import FoundationUtils; import Colors
import LoomCore
import LoomUI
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

    static func page() -> LoomScreenController {
        install()
        return try! LoomScreenController(.binary(Document(nodes: [Node(kind: .group)]).encoded()), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
    }

    static func install() {
        _ = installed
    }
}
