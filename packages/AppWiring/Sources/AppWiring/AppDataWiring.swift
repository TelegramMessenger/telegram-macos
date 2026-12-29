import ChatCore; import AuthUI
import Foundation
import FoundationUtils
import ImageCanvasUI
import InputDataUI
import LockdownDialogs
import LoomCore
import LoomSignalBridge
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import NewsUI
import PlatformServices
import SceneEffects
import SettingsUI
import SwiftSignalKit
import TelegramContext
import TelegramEngineBackend
import TelegramScreenBackend
import TelegramHelpers
import TelegramTheme
import TelegramUtils
import TranslationLanguages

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
    public static func application(_ shared: any SharedAccountContextProtocol, info: @escaping () -> LoomAppInfo,
                                   update: Signal<LoomAppUpdate, NoError>, updateAction: @escaping (LoomAppDataAction) -> Void,
                                   features: Signal<[String: Bool], NoError>, sendKeyChanged: @escaping (String) -> Void = { _ in },
                                   autostart: (isOn: () -> Bool, set: (Bool) -> Void)? = nil, systemProxy: SystemProxyFollower? = nil) -> LoomAppDataAppBackend {
        LockdownDialogsLoomScreens.applyImageRestriction()
        return LoomAppDataAppBackend(accountManager: shared.accountManager, hooks: LoomAppDataAppHooks(
            theme: theme, locale: locale, info: info, copy: copy, liteModeChanged: liteModeChanged, update: update, updateAction: updateAction,
            features: features, sendKeyChanged: sendKeyChanged, autostart: autostart, systemProxy: systemProxy, skins: skins, passlocked: shared.isPasscodeLocked))
    }

    public static var theme: Signal<LoomAppTheme, NoError> {
        appearanceSignal |> map { appearance in
            let theme = appearance.presentation
            return LoomAppTheme(dark: theme.colors.isDark, plainBackground: theme.controllerBackgroundMode == .plain, monochrome: theme.colors.parent.isMonochrome, name: theme.colors.name,
                                accent: LoomColorHex.clampedSRGB(theme.colors.accent, omittingOpaqueAlpha: true), bubbles: theme.bubbled, fontSize: Double(theme.fontSize), fontFamily: theme.fonts.id,
                                liquidGlassEnabled: System.liquidGlass, saturation: theme.contentFilter.saturation, tint: theme.contentFilter.tint.map { Int($0) })
        } |> distinctUntilChanged
    }

    public static func backend(_ app: @escaping () -> LoomAppDataAppBackend?) -> (LoomCall, LoomAppDataScope) -> (any LoomAppDataBackend)? {
        { call, scope in
            switch scope {
            case .app: app()
            case .auth: SignIn.data(for: call)
            case .account: AppCall.account(call)?.loomAppData
            }
        }
    }

    public static func install(_ libraries: LoomLibraries, deviceModel: @escaping () -> String = { Platform.current.application.deviceModelName }, transferAddress: @escaping (String) -> String? = { _ in nil }, appendShortcut: @escaping (String, String) -> Value = { _, _ in .null },
                               sidebarSymbol: @escaping (String, Double, Double, String) -> Value = { _, _, _, _ in .null }, backend: @escaping (LoomCall, LoomAppDataScope) -> (any LoomAppDataBackend)?) {
        libraries.implementSource("device.systemName") { _, _, update in
            update(.string(deviceModel()))
            return {}
        }
        LoomAppData.installTokenizer(libraries, settingsSearchWordTokens)
        LoomAppData.install(libraries, transferAddress: transferAddress, qrMatrix: { QRCode.matrix($0, level: "Q", scale: System.backingScale) },
                            formatPhone: { number in AppLinks.shared.current.map { formatPhoneNumber(context: $0, number: number) } ?? formatPhoneNumber(number) }, linkRuns: { text in
            let executor = LinkHooks.executor
            return textLinkRuns(in: text).map { run in
                let link = run.linked ? executor?.resolveLink(inAppLink.external(link: run.text, false)) : nil
                return ["text": .string(run.text), "link": link.map(Value.string) ?? .null]
            }
        }, fullDate: { stringForFullDate(timestamp: $0) }, listDate: { DateUtils.string(forMessageListDate: $0) }, formatDay: DateSelectorUtil.formatDay, shortTime: DateSelectorUtil.shortFormatTime,
        formatDistance: { stringForDistance(distance: $0) }, compareNames: SystemLanguage.compare, linkAddress: { EditImageCanvasLink(address: $0, title: "")?.url ?? "" }, detectExternalURL: { candidate in
            detectedTextLinks(in: candidate).first { $0.range == NSRange(location: 0, length: candidate.utf16.count) }?.text
        }, translationCatalog: {
            (Translate.normalizeLanguageCode(appAppearance.language.baseLanguageCode), Translate.codes.compactMap { entry in entry.code.first.map { ($0, entry.language) } }, Translate.supportedTranslationLanguages)
        }, appendShortcut: appendShortcut, sidebarSymbol: sidebarSymbol, newsPure: NewsLoomScreens.pure, backend: backend)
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

public extension AppAccountContext {
    var loomMedia: LoomNativeControlFactory? { { [weak self] element, _ in self.flatMap { LoomMediaControl.make(element, context: $0) ?? $0.premiumScene(element) } } }
    func premiumScene(_ element: any LoomMediaSlot) -> LoomNativeControl? { PremiumScene(element, environment: loomUI, account: self) }
}
