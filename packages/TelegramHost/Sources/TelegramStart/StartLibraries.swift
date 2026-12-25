import AuthUI
import Foundation
import FoundationUtils
import InputDataUI
import Localization
import LoomCore
import LoomSignalBridge
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramHelpers
import TelegramTheme
import TelegramUtils

final class StartLibraries {
    private let data: LoomAppDataAppBackend
    private unowned let window: PortableWindow
    private lazy var functions: LoomLibraries = {
        let libraries = Self.registry { [data] call, scope in
            switch scope {
            case .app: data
            case .auth: SignIn.data(for: call)
            case .account: Self.account(of: call)?.data
            case .mediaHistory: nil
            }
        }
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { [unowned self] _ in window }, menu: { [unowned self] _ in (context(), nil) }, opens: { [unowned self] id, _ in
            guard LoomScreenRegistry.entry(id) == nil else { return false }
            unavailable()
            return true
        }))
        for name in libraries.unimplemented where name.hasPrefix("navigate.") && libraries.function(name, kind: .action) != nil {
            libraries.implementAction(name) { [unowned self] _, _ in unavailable() }
        }
        return libraries
    }()

    static func registry(backend: @escaping (LoomCall, LoomAppDataScope) -> (any LoomAppDataBackend)?) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        LoomAppData.install(libraries, qrMatrix: { QRCode.matrix($0, level: "Q", scale: 2) }, formatPhone: formatPhoneNumber,
                            fullDate: stringForFullDate(timestamp:), listDate: { DateUtils.string(forMessageListDate: $0) },
                            formatDay: DateSelectorUtil.formatDay, shortTime: DateSelectorUtil.shortFormatTime,
                            formatDistance: stringForDistance(distance:), compareNames: SystemLanguage.compare, detectExternalURL: { candidate in
                                detectedTextLinks(in: candidate).first { $0.range == NSRange(location: 0, length: candidate.utf16.count) }?.text
                            }, backend: backend)
        libraries.implementSource("device.systemName") { _, _, update in
            update(.string(Platform.current.application.deviceModelName))
            return {}
        }
        return libraries
    }

    init(_ accounts: AccountManager<TelegramAccountManagerTypes>, window: PortableWindow) {
        self.window = window
        StartPeerMedia.install()
        data = LoomAppDataAppBackend(accountManager: accounts, hooks: LoomAppDataAppHooks(
            theme: appearanceSignal |> map { StartTheme.facts($0.presentation) } |> distinctUntilChanged,
            locale: appearanceSignal |> map {
                LoomAppLocale(language: $0.language.languageCode, baseLanguage: $0.language.baseLanguageCode, formats: SystemLanguage.formats, dates: LoomDateSettings.value)
            } |> distinctUntilChanged,
            info: { LoomAppInfo(name: "Telegram", channel: "portable", liquidGlass: false) },
            copy: { text, toast, _ in
                Platform.current.pasteboard.copy(text)
                if !toast.isEmpty { LoomAppUI.toast(toast, for: window) }
            },
            liteModeChanged: { DispatchQueue.main.async { telegramUpdateTheme(theme.new(), animated: false) } }, features: .single(["assistantTab": false, "plugins": false, "loomDeveloper": false])), hostObject: { _, _ in nil })
    }

    private func unavailable() { LoomAppUI.info(_NSLocalizedString("Error.AnError"), for: window) }

    private static func account(of call: LoomCall) -> StartContext? { (call.origin as? PlatformHost).flatMap { LoomScreenController.account(of: $0) as? StartContext } }

    func context() -> LoomUIContext {
        var context = LoomUIContext(theme: StartTheme.look(theme), localize: _NSLocalizedString)
        context.libraries = functions
        context.copyText = { Platform.current.pasteboard.copy($0) }
        context.format = { Value.localized($0, $1) }
        return context
    }
}
