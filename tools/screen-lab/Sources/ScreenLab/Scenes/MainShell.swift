import AppKit
import TGUIKit
import ChatListUI
import InputDataUI
import LoomCore
import LoomTelegram
import LoomCompiler
import LoomUI
import TelegramTheme
import ColorPalette
import ThemeSettings

enum MainShellScene {
    private static let wallpaperColors: [NSColor] = [
        NSColor(srgbRed: 0.22, green: 0.62, blue: 0.34, alpha: 1),
        NSColor(srgbRed: 0.72, green: 0.84, blue: 0.48, alpha: 1),
    ]
    private static let darkWallpaperColors: [NSColor] = [
        NSColor(srgbRed: 0.08, green: 0.24, blue: 0.18, alpha: 1),
        NSColor(srgbRed: 0.16, green: 0.36, blue: 0.28, alpha: 1),
    ]

    private final class TransparentPaneController: ViewController {
        override var backdorColor: NSColor { .clear }
        override var isOpaque: Bool { false }
        override var wantsContainerGlass: Bool { false }

        override init() {
            super.init()
            bar = NavigationBarStyle(height: 0)
            insets = NSEdgeInsets()
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            backgroundColor = .clear
            readyOnce()
        }

        override func updateLocalizationAndTheme(theme: PresentationTheme) {
            super.updateLocalizationAndTheme(theme: theme)
            backgroundColor = .clear
        }
    }

    private final class OpaquePaneController: ViewController {
        override init() {
            super.init()
            bar = NavigationBarStyle(height: 0)
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            readyOnce()
        }
    }

    private final class EmptyCarouselStub: LoomNativeControl {
        let view = NSView(frame: .zero)
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    private static func makeEmptyChatLoom() -> LoomScreenController {
        let url = Repo.url("packages/WidgetUI/Sources/WidgetUI/Loom/widget.emptychat.loomb")
        guard let data = try? LoomScreenBuild.binary(at: url, profile: .telegram) else {
            fatalError("widget.emptychat.loom does not compile at \(url.path)")
        }
        let libraries = LoomLibraries([LoomTelegramLibraries.emptyChat])
        libraries.implementSource("emptyChat.tipsPreference") { _, _, update in
            update(.bool(false))
            return {}
        }
        libraries.implementSource("emptyChat.carouselReady") { _, _, update in
            update(.bool(true))
            return {}
        }
        libraries.implementSource("emptyChat.appearance") { _, _, update in
            update(.record(["background": .string("background"), "bubbled": .bool(true)]))
            return {}
        }
        libraries.implementSource("emptyChat.onStage") { _, _, update in
            update(.bool(true))
            return {}
        }
        for action in ["saveTipsPreference", "clearSelection", "search", "previousTip", "nextTip"] {
            libraries.implementAction("emptyChat." + action) { _, _ in }
        }
        guard let screen = LoomScreens.make(
            .binary(data),
            environment: LabLoom.environment,
            account: nil,
            state: ["hiddenSpace": .bool(true)],
            libraries: libraries,
            media: { element, _ in
                element.style.image == "widgetEmptyChat:carousel" ? EmptyCarouselStub() : nil
            }
        ) as? LoomScreenController else {
            fatalError("widget.emptychat failed to instantiate")
        }
        screen.isEmbeddedPage = true
        return screen
    }

    private final class EmptyBackdropRig: View {
        let backgroundView = BackgroundView(frame: .zero)
        let navigation: NavigationViewController
        let sidebarShell: NSView
        let listShell: NSView
        let emptyController: ViewController
        private var sidebarWidth: CGFloat = 68
        private var listWidth: CGFloat = 148
        private var narrow = false

        init(frame: NSRect, window: Window?, empty: ViewController) {
            self.emptyController = empty
            if let window {
                self.navigation = MajorNavigationController(TransparentPaneController.self, empty, window)
            } else {
                self.navigation = NavigationViewController(empty, nil)
            }
            guard let backdrop = MainShellBench.backdrop(environment: LabLoom.environment, compact: false) else {
                fatalError("main.shell did not load")
            }
            self.listShell = backdrop
            let sidebar = View(frame: .zero)
            sidebar.backgroundColor = NSColor(white: 1, alpha: 0.25)
            sidebar.layer?.cornerRadius = 16
            self.sidebarShell = sidebar
            super.init(frame: frame)
            backgroundColor = .clear
            backgroundView.useSharedAnimationPhase = false
            backgroundView.backgroundMode = .gradient(colors: theme.colors.isDark ? MainShellScene.darkWallpaperColors : MainShellScene.wallpaperColors, rotation: 45)
            navigation.backgroundColor = .clear
            navigation.loadViewIfNeeded(bounds)
            addSubview(backgroundView)
            addSubview(navigation.view)
            addSubview(sidebarShell)
            addSubview(listShell)
            applyLayout(sidebar: 68, list: 148, narrow: false)
        }

        required init(frame frameRect: NSRect) { fatalError() }
        required init?(coder: NSCoder) { fatalError() }

        var isRendered: Bool {
            let emptyDone = (emptyController as? LoomScreenController)?.loomView?.hasPendingUpdate != true
            let shellDone = (listShell as? MainShellBackdrop)?.isRendered ?? true
            return emptyDone && shellDone
        }

        func applyLayout(sidebar: CGFloat, list: CGFloat, narrow: Bool) {
            sidebarWidth = sidebar
            listWidth = list
            self.narrow = narrow
            let size = bounds.size
            backgroundView.frame = bounds
            backgroundView.updateLayout(size: size, transition: .immediate)
            let leading = narrow ? 0 : sidebar + list
            navigation.slotLeadingInset = leading
            navigation.view.frame = bounds
            navigation.viewDidResized(size)
            sidebarShell.isHidden = narrow || sidebar <= 0
            if !sidebarShell.isHidden {
                sidebarShell.frame = NSRect(x: 10, y: 10, width: max(0, sidebar - 16), height: max(0, size.height - 20))
            }
            listShell.isHidden = narrow
            if !listShell.isHidden {
                let listFrame = NSRect(x: sidebar + 4, y: 10, width: max(0, list - 10), height: max(0, size.height - 20))
                listShell.frame = listFrame
                listShell.layoutSubtreeIfNeeded()
            }
        }

        override func layout() {
            super.layout()
            applyLayout(sidebar: sidebarWidth, list: listWidth, narrow: narrow)
        }

        override func updateLocalizationAndTheme(theme: PresentationTheme) {
            super.updateLocalizationAndTheme(theme: theme)
            backgroundView.backgroundMode = .gradient(colors: theme.colors.isDark ? MainShellScene.darkWallpaperColors : MainShellScene.wallpaperColors, rotation: 45)
            backgroundView.updateLayout(size: bounds.size, transition: .immediate)
            navigation.backgroundColor = .clear
            navigation.updateLocalizationAndTheme(theme: theme)
            (listShell as? AppearanceViewProtocol)?.updateLocalizationAndTheme(theme: theme)
        }
    }

    private static func renderBitmap(_ view: NSView) -> CGImage? {
        guard let layer = view.layer else { return nil }
        view.layoutSubtreeIfNeeded()
        func display(_ layer: CALayer) {
            layer.displayIfNeeded()
            layer.sublayers?.forEach(display)
        }
        display(layer)
        let w = Int(view.bounds.width.rounded())
        let h = Int(view.bounds.height.rounded())
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        layer.render(in: ctx)
        return ctx.makeImage()
    }

    private static func pixel(_ image: CGImage, x: Int, y: Int) -> (Int, Int, Int, Int) {
        let rgba = Shot.rgba(image, width: image.width, height: image.height)
        let idx = (y * image.width + x) * 4
        return (Int(rgba[idx]), Int(rgba[idx + 1]), Int(rgba[idx + 2]), Int(rgba[idx + 3]))
    }

    private static func maxChannelDiff(_ a: (Int, Int, Int, Int), _ b: (Int, Int, Int, Int)) -> Int {
        max(abs(a.0 - b.0), max(abs(a.1 - b.1), abs(a.2 - b.2)))
    }

    static func checkEmptyBackdrop() -> Bool {
        Bootstrap.install()
        _ = LabLoom.environment
        let size = NSMakeSize(720, 480)
        let window = Window(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let empty = makeEmptyChatLoom()
        let rig = EmptyBackdropRig(frame: NSRect(origin: .zero, size: size), window: window, empty: empty)
        window.contentView?.addSubview(rig)
        defer {
            rig.removeFromSuperview()
            window.close()
        }

        func verifyWallpaper(_ label: String, points: [(String, Int, Int)]) -> Bool {
            guard Measure.spin(until: { rig.isRendered }) else {
                print("FAIL \(label): not rendered")
                return false
            }
            guard let full = renderBitmap(rig), let bg = renderBitmap(rig.backgroundView) else {
                print("FAIL \(label): render failed")
                return false
            }
            for (name, x, y) in points {
                let got = pixel(full, x: x, y: y)
                let expected = pixel(bg, x: x, y: y)
                let delta = maxChannelDiff(got, expected)
                if delta > 4 {
                    print("FAIL \(label) at \(name) (\(x),\(y)): got=\(got) expected=\(expected) delta=\(delta)")
                    return false
                }
            }
            return true
        }

        guard empty.backdorColor == .clear, !empty.isOpaque, empty.backgroundColor == .clear else {
            print("FAIL empty controller properties: backdorColor=\(empty.backdorColor) isOpaque=\(empty.isOpaque) backgroundColor=\(empty.backgroundColor)")
            return false
        }

        let dualPoints = [("sidebar-gutter", 4, 240), ("top-gutter", 140, 4), ("split-gutter", 214, 240), ("empty-right", 480, 240)]
        let chat = TransparentPaneController()
        rig.navigation.push(chat, false)
        if !verifyWallpaper("chat-open", points: dualPoints) { return false }

        rig.navigation.back(animated: false)
        guard rig.navigation.controller === empty else {
            print("FAIL pop did not return to empty controller")
            return false
        }
        if !verifyWallpaper("closed-empty-dual", points: dualPoints) { return false }

        rig.applyLayout(sidebar: 68, list: 70, narrow: false)
        let collapsedPoints = [("sidebar-gutter", 4, 240), ("top-gutter", 100, 4), ("split-gutter", 136, 240), ("empty-right", 480, 240)]
        if !verifyWallpaper("closed-empty-collapsed", points: collapsedPoints) { return false }

        rig.applyLayout(sidebar: 0, list: 0, narrow: true)
        let narrowPoints = [("left", 40, 240), ("center", 360, 240), ("right", 680, 240)]
        if !verifyWallpaper("closed-empty-narrow", points: narrowPoints) { return false }

        rig.applyLayout(sidebar: 68, list: 148, narrow: false)
        let opaque = OpaquePaneController()
        rig.navigation.push(opaque, false)
        rig.navigation.back(animated: false)
        if !verifyWallpaper("after-opaque-pop", points: dualPoints) { return false }

        let darkTheme = generateTheme(palette: nightAccentPalette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: System.liquidGlass)
        telegramUpdateTheme(darkTheme, window: nil, animated: false)
        rig.updateLocalizationAndTheme(theme: darkTheme)
        guard empty.backdorColor == .clear, !empty.isOpaque, empty.backgroundColor == .clear else {
            print("FAIL dark theme switch properties: backdorColor=\(empty.backdorColor) isOpaque=\(empty.isOpaque) backgroundColor=\(empty.backgroundColor)")
            return false
        }
        if !verifyWallpaper("theme-switch-dark", points: dualPoints) { return false }

        let lightTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: System.liquidGlass)
        telegramUpdateTheme(lightTheme, window: nil, animated: false)
        rig.updateLocalizationAndTheme(theme: lightTheme)
        if !verifyWallpaper("theme-switch-light", points: dualPoints) { return false }

        print("main-backdrop-checks: ok")
        return true
    }
}
