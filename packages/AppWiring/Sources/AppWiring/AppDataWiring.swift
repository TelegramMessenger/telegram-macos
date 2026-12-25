import InputDataUI
import LoomCore
import LoomSignalBridge
import LoomTelegram
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramEngineBackend
import TelegramTheme

public enum AppCall {
    public static func account(_ call: LoomCall) -> (any AppAccountContext)? {
        (call.origin as? PlatformHost).flatMap { LoomScreenController.account(of: $0) as? any AppAccountContext }
    }

    public static func window(_ call: LoomCall) -> HandlerWindow? {
        originWindow(call) ?? account(call)?.window ?? (Platform.current.application.keyWindow as? HandlerWindow)
    }

    public static func stageWindow(_ call: LoomCall) -> HandlerWindow? {
        window(call) ?? Platform.current.application.openWindows.lazy.compactMap { $0 as? StageWindow }.first(where: \.isMainWindow)
    }

    public static func originWindow(_ call: LoomCall) -> HandlerWindow? {
        (call.origin as? PlatformHost)?.hostWindow as? HandlerWindow
    }
}

public enum AppData {
    public static var theme: Signal<LoomAppTheme, NoError> {
        appearanceSignal |> map { appearance in
            let theme = appearance.presentation
            return LoomAppTheme(dark: theme.colors.isDark, plainBackground: theme.controllerBackgroundMode == .plain, monochrome: theme.colors.parent.isMonochrome, name: theme.colors.name,
                                accent: LoomColorHex.clampedSRGB(theme.colors.accent, omittingOpaqueAlpha: true), bubbles: theme.bubbled, fontSize: Double(theme.fontSize), fontFamily: theme.fonts.id,
                                liquidGlassEnabled: System.liquidGlass, saturation: theme.contentFilter.saturation, tint: theme.contentFilter.tint.map { Int($0) })
        } |> distinctUntilChanged
    }

    public static var locale: Signal<LoomAppLocale, NoError> {
        appearanceSignal |> map { LoomAppLocale(language: $0.language.languageCode, baseLanguage: $0.language.baseLanguageCode, formats: SystemLanguage.formats, dates: LoomDateSettings.value) } |> distinctUntilChanged
    }

    public static func copy(_ text: String, toast: String, call: LoomCall) {
        Platform.current.pasteboard.copy(text)
        if !toast.isEmpty, let window = AppCall.window(call) { LoomAppUI.toast(toast, for: window) }
    }

    public static func liteModeChanged() { delay(0.1, closure: { telegramUpdateTheme(TelegramTheme.theme.new(), animated: false) }) }
}
