import AppWiring
import Foundation; import Strings
import InputDataUI
import Localization
import LoomCore; import LoomSignalBridge; import LoomUI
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
    let screen: LoomEmbeddedScreen?

    public init(_ failure: StartFailure, size: CGSize, isDark: Bool? = nil) {
        StartTheme.install { .standart }
        let night = isDark ?? (Platform.current.application.effectiveAppearance == .dark)
        telegramUpdateTheme(updateTheme(with: ThemePaletteSettings.defaultTheme.applyingNight(night, AutoNightThemePreferences.defaultSettings.theme)), animated: false)
        let libraries = StartLibraries.registry { _, _ in nil }, environment = LoomUIEnvironment { StartLibraries.context(libraries) }
        window = PortableWindow(size: size)
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { [unowned window] in window }, loomEnvironment: { _ in environment }))
        let buttons = (failure.canTryAgain ? ["AppDelegate.TryAgain"] : []) + ["AppDelegate.Quit"], retries = failure.canTryAgain
        let message: Value = ["title": .string(failure.title), "info": .string(failure.info), "infoColor": .string(theme.colors.darkGrayText.loomSRGBHex(uppercase: false)), "buttons": .list(buttons.map { .string(_NSLocalizedString($0)) })]
        screen = LoomEmbeddedScreen(.bundled(id: "alerts.startup", bundle: AlertsLoomScreens.loomBundle), environment: environment, account: nil, frame: CGRect(x: 0, y: 0, width: 350, height: size.height), state: ["m": message])
        window.root.backgroundColor = environment.context.theme.colors["background"] ?? theme.colors.background.cgColor
        if let view = screen?.view {
            view.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
            view.onUpdate = { [weak self] _ in self?.center() }
            window.root.addSubview(view)
            center()
        }
        screen?.onEvent = { [weak self] _, values in self?.close(tryingAgain: retries && values.first?.asInt == 0) }
        for (key, answer) in [(KeyboardKey.Return, retries), (.Escape, false)] {
            window.set(key, nil, with: self) { [weak self] _ in
                self?.close(tryingAgain: answer)
                return .invoked
            }
        }
        window.makeKeyAndOrderFront(nil)
    }

    private func center() {
        guard let view = screen?.view, let content = view.firstScroll()?.contentSize.height, content > 0 else { return }
        let room = window.root.bounds.size, size = CGSize(width: view.frame.width, height: min(content, room.height))
        let frame = CGRect(origin: CGPoint(x: ((room.width - size.width) / 2).rounded(), y: ((room.height - size.height) / 2).rounded()), size: size)
        if view.frame != frame { view.frame = frame }
    }

    func close(tryingAgain: Bool) {
        triesAgain = tryingAgain
        window.close()
    }
}
