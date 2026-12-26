import AppWiring
import FeatureScreensUI
import Foundation
import InputDataUI
import InputTextView
import Localization
import LockdownDialogs
import LoomCore
import LoomSignalBridge
import LoomTelegram
import LoomTelegramAPI
import LoomUI
import ModelPreviewUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramScreenBackend
import TelegramTheme

final class StartLibraries {
    private let data: LoomAppDataAppBackend
    private static var isShowingError = false
    private unowned let window: PortableWindow
    private(set) var unavailableNames: [String] = []
    private lazy var functions: LoomLibraries = {
        let libraries = Self.registry(backend: AppData.backend { [data] in data })
        Self.connectInterface(libraries, window: window)
        AppLibrary.install(libraries, walletBalance: { _ in .single(nil) })
        for name in libraries.unimplemented where name.hasPrefix("navigate.") && libraries.function(name, kind: .action) != nil {
            unavailableNames.append(name)
            libraries.implementAction(name) { [unowned self] _, _ in unavailable() }
        }
        return libraries
    }()

    static func connectInterface(_ libraries: LoomLibraries, window: PortableWindow) {
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { [unowned window] in AppCall.account($0)?.window ?? window }, account: AppCall.account, menu: { [unowned libraries] _ in (context(libraries), LoomMediaControl.menuFactory(StartContext.current)) }, opens: { [unowned window] id, _ in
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

    init(_ shared: StartShared, window: PortableWindow, updates: StartUpdates? = nil) {
        self.window = window
        let channel = "portable"
        AppHooks.install { StartContext.current }
        AppHooks.installCrashReportCard(channel: channel)
        data = LoomAppDataAppBackend(accountManager: shared.accountManager, hooks: LoomAppDataAppHooks(
            theme: AppData.theme, locale: AppData.locale,
            info: { LoomAppInfo(name: "Telegram", channel: channel, liquidGlass: false) },
            copy: { AppData.copy($0, toast: $1, call: $2) }, liteModeChanged: AppData.liteModeChanged,
            update: updates?.states ?? .single(LoomAppUpdate(status: "uptodate")), updateAction: { [weak updates] in updates?.perform($0) }, features: .single(["assistantTab": false, "plugins": true, "loomDeveloper": false]),
            proxy: .settings, systemProxy: shared.systemProxy, skins: AppData.skins, speech: AppData.speech, speechCommand: AppData.speechCommand, passlocked: shared.isPasscodeLocked, lockdown: LockdownDialogsLoomScreens.settings { _ in window }, confirmSlider: LockdownDialogsLoomScreens.sliderHooks, passcodeMeasure: PasscodeLoomScreens.measure, modelViewer: ModelPreviewLoomScreens.perform), hostObject: { _, _ in nil })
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
        var context = AppTheme.context(AppTheme.loomTheme(theme), libraries: libraries)
        context.locale = SystemLanguage.formats
        #if DEBUG
        context.liveAppearance = LiveLoom.appearance
        #endif
        return context
    }
}
