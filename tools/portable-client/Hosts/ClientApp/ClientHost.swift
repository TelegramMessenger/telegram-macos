#if os(Linux) || os(Windows)
import ColorPalette
import Foundation
import InputDataUI
import LoomCore
import LoomNavigation
import LoomSignalBridge
@_exported import LoomTelegram
import LoomUI
import TelegramTheme
import ThemeSettings

final class ClientHost {
    private static let installed: Void = {
        DesktopStage.install()
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in LoomImage(size: .zero) }, icons: generateIcons(from:bubbled:), setDefaultTheme: { _ in
            telegramUpdateTheme(updateTheme(with: ThemePaletteSettings.defaultTheme.withUpdatedPalette(Screen.theme == "Night" ? nightAccentPalette : dayClassicPalette)), window: nil, animated: false)
        }, liteMode: { .standart }, darkAppearance: { TelegramTheme.theme }))
    }()

    private let window = PortableWindow(size: CGSize(width: 300, height: 600)), controller: LoomScreenController, stage: DesktopStage
    let screen: Screen, page: Screen

    init(_ id: String, _ options: Options, state: [String: Value], strings: Environment, library: ClientLibraries) throws {
        _ = Self.installed
        let window = window, prelude = try Prelude.cached(options.prelude), file = try options.screen ?? { throw Failure(id) }()
        let document = try Screen.compiled(file, prelude), libraries = library.libraries(prelude.libraries, for: document)
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { window }))
        LoomDownloadedScreens.provider = { [data = document.encoded()] in $0 == id ? data : nil }
        Screen.hostedImages = { try? Images.cached(icons: options.icons, media: options.media) }
        let environment = LoomUIEnvironment {
            var context = LoomUIContext(theme: Self.colors(options), localize: strings.localized)
            context.libraries = libraries
            return context
        }
        controller = try LoomScreenController(.bundled(id: id, bundle: .main), environment: environment, state: state)
        controller.barHeight = 0
        window.present(controller)
        stage = try DesktopStage(window, title: id)
        guard let page = controller.loomView?.surface as? Screen else { throw Failure(id) }
        (screen, self.page, library.screen) = (stage.embed(), page, page)
        controller.viewWillAppear(false)
        controller.viewDidAppear(false)
    }

    private static func colors(_ options: Options) -> LoomTheme {
        guard let palette = try? Palette(file: Screen.colors ?? options.theme, name: Screen.theme ?? "Day") else { return .light }
        return LoomTheme(colors: palette.colors.mapValues { LoomColor(red: $0.r, green: $0.g, blue: $0.b, alpha: $0.a) }, fontSizes: palette.fonts, isDark: palette.isDark)
    }

    deinit {
        controller.viewWillDisappear(false)
        controller.viewDidDisappear(false)
        controller.didRemovedFromStack()
    }
}
#endif
