import AppWiring
import Foundation
import InputDataUI
import Localization
import LoomUI
import PlatformServices
import TelegramTheme
import ThemeSettings

public struct StartFailure {
    public let title, info: String, canTryAgain: Bool

    public var text: String { title + "\n" + info }

    public init(_ error: Error) {
        let isNewer = error is TelegramStart.NewerProfile
        title = _NSLocalizedString(isNewer ? "AppDelegate.NewerData" : "AppDelegate.DataUnavailable")
        info = isNewer ? _NSLocalizedString("AppDelegate.NewerDataInfo") : (error as? CustomStringConvertible)?.description ?? error.localizedDescription
        canTryAgain = !isNewer
    }
}

public final class StartFailureWindow {
    public let window: PortableWindow
    public private(set) var triesAgain = false

    public init(_ failure: StartFailure, size: CGSize, isDark: Bool? = nil) {
        StartTheme.install { .standart }
        let night = isDark ?? (Platform.current.application.effectiveAppearance == .dark)
        telegramUpdateTheme(updateTheme(with: ThemePaletteSettings.defaultTheme.applyingNight(night, AutoNightThemePreferences.defaultSettings.theme)), animated: false)
        let libraries = StartLibraries.registry { _, _ in nil }, environment = LoomUIEnvironment {
            var context = LoomUIContext(theme: AppTheme.loomTheme(theme), localize: _NSLocalizedString)
            context.libraries = libraries
            return context
        }
        window = PortableWindow(size: size)
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { [unowned window] in window }, loomEnvironment: { _ in environment }))
        window.makeKeyAndOrderFront(nil)
        let quit = _NSLocalizedString("AppDelegate.Quit")
        if failure.canTryAgain {
            LoomAppUI.ask(failure.info, title: failure.title, ok: _NSLocalizedString("AppDelegate.TryAgain"), cancel: quit, for: window, reply: { [weak self] answer in self?.close(tryingAgain: answer.ok) })
        } else {
            LoomAppUI.info(failure.info, title: failure.title, ok: quit, for: window, closed: { [weak self] _ in self?.window.close() })
        }
    }

    func close(tryingAgain: Bool) {
        triesAgain = tryingAgain
        window.close()
    }
}
