import InputDataUI
import LoomCore
import LoomSignalBridge
import LoomTelegram
import LoomUI
import OnDeviceSpeech
import PlatformServices
import SceneEffects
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

    public static var speech: Signal<LoomAppSpeech, NoError> {
        SpeechModels.shared.settings() |> map { now in
            let languages = now.languages.map { LoomAppSpeechLanguage(language: $0.language, bytes: $0.bytes, state: state($0.state), modelDownloading: $0.modelDownloading, downloadGivenUp: $0.downloadGivenUp, variants: $0.variants) }
            return LoomAppSpeech(available: now.available, autoDetect: now.autoDetect, enabledLanguages: now.enabledLanguages, variants: now.variants, liveText: now.liveText,
                                 localTranscriptionPremium: now.localTranscriptionPremium, localTranscriptionFree: now.localTranscriptionFree, languages: languages, hasDownloads: now.hasDownloads)
        }
    }

    private static func state(_ state: SpeechModelState) -> LoomAppSpeechLanguage.State {
        switch state {
        case .notDownloaded: .notDownloaded
        case let .downloading(progress): .downloading(progress)
        case let .paused(progress): .paused(progress)
        case .downloaded: .downloaded
        case .updateAvailable: .updateAvailable
        }
    }

    public static func speechCommand(_ command: LoomAppSpeechCommand) {
        let models = SpeechModels.shared
        switch command {
        case .refresh: models.refresh()
        case let .select(autoDetect, languages): models.setSelection(autoDetect: autoDetect, languages: languages)
        case let .variant(language, code): models.setVariant(language: language, code: code)
        case let .liveText(enabled): models.setTranscribesWhileRecording(enabled)
        case let .localTranscription(onDevice, isPremium): models.setLocalTranscription(onDevice: onDevice, isPremium: isPremium)
        case let .download(language): models.download(language: language)
        case let .pause(language): models.pause(language: language)
        case .deleteModels: models.deleteModels()
        }
    }

    public static func liteModeChanged() { delay(0.1, closure: { telegramUpdateTheme(TelegramTheme.theme.new(), animated: false) }) }
}

public extension AppAccountContext {
    func premiumScene(_ element: Element) -> LoomNativeControl? { PremiumScene(element, environment: loomUI, account: self) }
}
