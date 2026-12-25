import AppWiring
import AuthUI
import FeatureScreensUI
import Foundation
import InputDataUI
import Localization
import LockdownDialogs
import LoomCore
import LoomSignalBridge
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import ModelPreviewUI
import PlatformServices
import SettingsUI
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramTheme

final class StartLibraries {
    private let data: LoomAppDataAppBackend
    private static var isShowingError = false
    private unowned let window: PortableWindow
    private(set) var unavailableNames: [String] = []
    private lazy var functions: LoomLibraries = {
        let libraries = Self.registry { [data] call, scope in
            switch scope {
            case .app: data
            case .auth: SignIn.data(for: call)
            case .account: AppCall.account(call)?.loomAppData
            case .mediaHistory: nil
            }
        }
        Self.connectInterface(libraries, window: window)
        AppLibrary.install(libraries, walletBalance: { _ in .single(nil) })
        for name in libraries.unimplemented where name.hasPrefix("navigate.") && libraries.function(name, kind: .action) != nil {
            unavailableNames.append(name)
            libraries.implementAction(name) { [unowned self] _, _ in unavailable() }
        }
        return libraries
    }()

    static func connectInterface(_ libraries: LoomLibraries, window: PortableWindow) {
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { [unowned window] _ in window }, menu: { [unowned libraries] _ in (context(libraries), LoomMediaControl.menuFactory(StartContext.current)) }, opens: { [unowned window] id, _ in
            guard LoomScreenRegistry.entry(id) == nil else { return false }
            unavailable(in: window)
            return true
        }))
    }

    static func registry(backend: @escaping (LoomCall, LoomAppDataScope) -> (any LoomAppDataBackend)?) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        AppData.install(libraries, backend: backend)
        libraries.implementSource("device.systemName") { _, _, update in
            update(.string(Platform.current.application.deviceModelName))
            return {}
        }
        return libraries
    }

    init(_ shared: StartShared, window: PortableWindow) {
        self.window = window
        AppHooks.install { StartContext.current }
        SettingsHooks.install(AppHooks.settings())
        SelectColorHooks.install(.placeholder)
        data = LoomAppDataAppBackend(accountManager: shared.accountManager, hooks: LoomAppDataAppHooks(
            theme: AppData.theme, locale: AppData.locale,
            info: { LoomAppInfo(name: "Telegram", channel: "portable", liquidGlass: false) },
            copy: { AppData.copy($0, toast: $1, call: $2) }, liteModeChanged: AppData.liteModeChanged, features: .single(["assistantTab": false, "plugins": false, "loomDeveloper": false]),
            speech: AppData.speech, speechCommand: AppData.speechCommand, passlocked: shared.isPasscodeLocked, lockdown: LockdownDialogsLoomScreens.settings { _ in window }, confirmSlider: LockdownDialogsLoomScreens.sliderHooks, passcodeMeasure: PasscodeLoomScreens.measure, modelViewer: ModelPreviewLoomScreens.perform), hostObject: { _, _ in nil })
    }

    func unavailable() { Self.unavailable(in: window) }
    private static func unavailable(in window: PortableWindow) {
        guard !isShowingError else { return }
        isShowingError = true
        defer { isShowingError = false }
        LoomAppUI.info(_NSLocalizedString("Error.AnError"), for: window)
    }

    func context() -> LoomUIContext { Self.context(functions) }

    static func context(_ libraries: LoomLibraries) -> LoomUIContext {
        var context = LoomUIContext(theme: AppTheme.loomTheme(theme), localize: _NSLocalizedString)
        context.libraries = libraries
        context.locale = SystemLanguage.formats
        context.nativeControls = [.textField]
        context.copyText = { Platform.current.pasteboard.copy($0) }
        context.format = { Value.localized($0, $1) }
        return context
    }
}
