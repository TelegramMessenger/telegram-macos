import AppWiring
import BuildConfig
import FeatureScreensUI
import Foundation
import InputDataUI
import LoomSignalBridge
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import ThemeSettings
import WindowChrome

final class StartLock {
    private var modal: ModalPresentable?

    @discardableResult static func connect(_ window: PortableWindow, isDark: Bool?) -> LoomUIEnvironment {
        StartTheme.install { .standart }
        let dark = isDark ?? (Platform.current.application.effectiveAppearance == .dark)
        telegramUpdateTheme(updateTheme(with: .defaultTheme.withUpdatedToDefault(dark: dark)), animated: false)
        let libraries = StartLibraries.registry { _, _ in nil }
        let environment = LoomUIEnvironment(themeKey: { ObjectIdentifier(theme) }, retheme: { _ in }) { StartLibraries.context(libraries) }
        StartLibraries.connectInterface(libraries, window: window)
        WindowChrome.install()
        NavigationBarStyle.makeContext = { StartLibraries.context(libraries) }
        LoomModals.makeContext = NavigationBarStyle.makeContext
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { [window] in window }, loomEnvironment: { _ in environment }, globalLinkExecutor: { nil }))
        window.root.backgroundColor = theme.colors.background.cgColor
        return environment
    }

    init(_ folder: StartFolder, window: PortableWindow, isDark: Bool?, warn: @escaping (String) -> Void, opened: @escaping (ValueBoxEncryptionParameters) -> Void) {
        let environment = Self.connect(window, isDark: isDark)
        let flow = ColdStartLaunchFlow(encryption: folder.key, openAccountsMetadata: { .ok }, launch: { unlocked in
            guard let encryption = DatabaseKey.encryption(unlocked) else { return .damaged }
            DispatchQueue.main.async { opened(encryption) }
            return .ok
        }, passcodeAccepted: { _ in })
        let session = ColdStartLock(status: flow.initialStatus(), passcode: flow.passcodeState(), checkNextValue: flow.check, retry: flow.retry, passcodeState: flow.passcodeState, logoutImpl: { Signal { subscriber in
            if folder.erase() { DispatchQueue.main.async { AppLock.startOver(relaunches: folder.relaunches) } } else { subscriber.putNext(false) }
            return EmptyDisposable
        } |> runOn(.concurrentDefaultQueue()) })
        window.rootController = LoomScreenHost(frame: window.root.bounds)
        window.makeKeyAndOrderFront(nil)
        modal = LoomScreens.modal("passcode.coldstart", environment: environment, native: ["lock": session])
        if let modal { LoomScreens.present(modal, for: window) } else { warn("The lock screen can't be loaded") }
    }

    func close() { modal?.close() }
}
