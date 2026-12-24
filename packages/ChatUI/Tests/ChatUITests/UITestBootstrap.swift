import AppKit
import CoreAudio
import InstantPageRendering
import LoomAppKit; import FoundationUtils; import Colors
import LoomCore
import LoomUI
import ColorPalette
import ThemeSettings
import TelegramTheme
import ChatHistoryModel
import ChatUI
@testable import InputDataUI
@testable import LockdownMode

enum UITestBootstrap {
    private static var retained: [NSImage] = []
    static func window(size: CGSize = .zero, deferred: Bool = true) -> Window {
        Window(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: deferred)
    }

    private static let inputWindow: Window = {
        let window = UITestBootstrap.window()
        window.isReleasedWhenClosed = false
        return window
    }()

    static let silenced: Bool = {
        var isAudible: UInt32 = 0
        var property = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessIsAudible, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, UInt32(MemoryLayout<UInt32>.size), &isAudible) == noErr
    }()

    private static let installed: Void = {
        precondition(silenced, "the tests would play sounds")
        LockdownMode.defaults = UserDefaults(suiteName: "ChatUITests.lockdown") ?? .standard
        LockdownMode.defaults.removePersistentDomain(forName: "ChatUITests.lockdown")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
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
            let image = TestImages.named(name)
            _ = image.setName(name)
            retained.append(image)
        }
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { LoomImage(TestImages.theme($0)) },
            icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { theme }))
        InstantPageRenderHooks.install(InstantPageRenderHooks(renderMath: { _, _, _, _, _ in
            let size = CGSize(width: 20, height: 16)
            let image = NSImage(size: size, flipped: false) { rect in
                PlatformColor.black.nsColor.setFill()
                rect.fill()
                return true
            }
            return InstantPageMathRenderResult(image: LoomImage(image), size: size, width: size.width, ascent: 12, descent: 4)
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
