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
import TelegramContext
import TelegramCore
import TelegramTheme
import ThemeSettings
import WindowChrome

final class StartLock {
    private let folder: StartFolder, window: PortableWindow, isDark: Bool?, warn: (String) -> Void, opened: (ValueBoxEncryptionParameters) -> Void
    private var modal: ModalPresentable?, progress: DatabaseUpgradeOverlay?, environment: LoomUIEnvironment?
    private let quitting: NSObjectProtocol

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
        (self.folder, self.window, self.isDark, self.warn, self.opened) = (folder, window, isDark, warn, opened)
        quitting = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.willTerminate), object: nil, queue: nil) { _ in
            DatabaseKeyMigrationExitGuard.shared.applicationWillTerminate()
        }
    }

    func start() {
        var starting = true
        let flow = ColdStartLaunchFlow(encryption: folder.key, openAccountsMetadata: { .ok }, launch: { [self] unlocked in
            switch prepareDatabaseKeyLaunch(rootPath: folder.url.path, unlocked: unlocked, rotate: { databaseKeyAfterUnlock(folder.key, unlocked: $0) }) {
            case let .blocked(status): return status
            case let .launch(encryption): if starting { opened(encryption) } else { DispatchQueue.main.async { [self] in opened(encryption) } }
            case let .migrate(encryption): if starting { migrate(encryption) } else { DispatchQueue.main.async { [self] in migrate(encryption) } }
            }
            return .ok
        }, passcodeAccepted: { _ in })
        let launched = flow.launchWithoutPasscode()
        starting = false
        if !launched { ask(flow) }
    }

    private func migrate(_ encryption: ValueBoxEncryptionParameters) {
        _ = preparedEnvironment()
        modal?.close()
        progress = DatabaseUpgradeOverlay(size: window.root.bounds.size)
        progress?.setProgress(0)
        progress?.show(in: window)
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.global().async { [self] in
            let report = migrateDatabaseKeyDatabases(rootPath: folder.url.path, encryptionParameters: encryption, accountsMetadata: true) { value in
                DispatchQueue.main.async { [self] in progress?.setProgress(value) }
            }
            Logger.shared.log("DatabaseKey", "launch migration complete: \(report.complete), \(report.results), skipped \(report.skipped)")
            DispatchQueue.main.async { [self] in opened(encryption) }
        }
    }

    private func preparedEnvironment() -> LoomUIEnvironment {
        if let environment { return environment }
        let environment = Self.connect(window, isDark: isDark)
        window.rootController = LoomScreenHost(frame: window.root.bounds)
        self.environment = environment
        return environment
    }

    private func ask(_ flow: ColdStartLaunchFlow) {
        let environment = preparedEnvironment()
        let session = ColdStartLock(status: flow.initialStatus(), passcode: flow.passcodeState(), checkNextValue: flow.check, retry: flow.retry, passcodeState: flow.passcodeState, logoutImpl: { [folder] in Signal { subscriber in
            if folder.erase() { DispatchQueue.main.async { AppLock.startOver(relaunches: folder.relaunches) } } else { subscriber.putNext(false) }
            return EmptyDisposable
        } |> runOn(.concurrentDefaultQueue()) })
        window.makeKeyAndOrderFront(nil)
        modal = LoomScreens.modal("passcode.coldstart", environment: environment, native: ["lock": session])
        if let modal { LoomScreens.present(modal, for: window) } else { warn("The lock screen can't be loaded") }
    }

    func close() {
        modal?.close()
        modal = nil
        progress?.dismiss()
    }

    deinit { NotificationCenter.default.removeObserver(quitting) }
}
