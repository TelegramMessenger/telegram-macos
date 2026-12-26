import AppWiring
import ChatListUI
import ColorPalette
import InputDataUI
import NetworkPrimitives
import LoomUI
import Foundation
import Postbox
import SettingsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import FoundationUtils; import PlatformServices
import ThemeSettings

final class ApplicationServices {
    private let subscriptions = DisposableSet()
    private let networkSettings = MetaDisposable()
    private let appearance = ValuePromise(true)
    private weak var app: AppDelegate?

    init(_ app: AppDelegate, setInterfaceScale: @escaping (Int) -> Void) {
        self.app = app
        subscriptions.add((FastSettings.interfaceScaleSignal |> deliverOnMainQueue).start(next: setInterfaceScale))
    }

    func stop() {
        networkSettings.dispose()
        subscriptions.dispose()
    }

    deinit { stop() }

    func observe(_ center: NotificationCenter, _ name: Notification.Name, object: AnyObject? = nil, queue: OperationQueue? = nil, action: @escaping () -> Void) {
        let token = center.addObserver(forName: name, object: object, queue: queue) { _ in action() }
        subscriptions.add(ActionDisposable { center.removeObserver(token) })
    }

    func observeScreens(_ action: @escaping () -> Void) {
        let observation = Platform.current.screens.observeParameters(action)
        subscriptions.add(ActionDisposable { observation.cancel() })
    }

    func observeAppearance(accountManager: AccountManager<TelegramAccountManagerTypes>, launchTheme: LaunchThemeSettings,
                           localization: LaunchLocalization, window: PlatformWindow & PlatformAppearanceWindow) {
        let backingProperties = ValuePromise<CGFloat>(System.backingScale, ignoreRepeated: true)
        subscriptions.add(AppTheme.follow(accountManager, launch: launchTheme, scale: backingProperties.get()) { [weak self] apply in
            guard let app = self?.app else { return }
            if app.currentApplicationContext == nil { return apply(window) }
            app.enumerateApplicationContexts { apply($0.context.window); $0.applyNewTheme() }
            app.supportAccountContextValue?.chats.contexts.forEach { apply($0.window) }
        })
        observe(.default, Platform.current.application.notification(.windowDidChangeBacking), object: window) {
            System.updateScaleFactor(window.backingScaleFactor)
            backingProperties.set(System.backingScale)
        }
        subscriptions.add(followNightTheme(accountManager: accountManager, appearanceChanges: appearance.get(), systemIsDark: { Platform.current.application.effectiveAppearance == .dark }))
        if let app { subscriptions.add(app.language.follow(accountManager, after: localization)) }
    }

    static func protectCaches(_ mediaBox: MediaBox, rootPath: String) {
        let wallpapersPath = rootPath + "/Wallpapers"
        let lottieCachePath = rootPath + "/lottie-animations"
        let movedLegacyLottieCache = prepareLottieFrameCacheDirectory()
        mediaBox.protect(directory: wallpapersPath)
        mediaBox.protect(directory: lottieCachePath)
        if mediaBox.isEncryptionConfigured {
            let marker = lottieCachePath + "/.plain-caches-removed"
            if movedLegacyLottieCache || !FileManager.default.fileExists(atPath: marker) {
                let quarantine = quarantinePlainCacheDirectory(lottieCachePath, rootPath: rootPath)
                let _ = FileManager.default.createFile(atPath: marker, contents: Data())
                if quarantine == nil {
                    let removed = removePlainCacheFiles(inDirectory: lottieCachePath)
                    Logger.shared.log("MediaEncryption", "removed \(removed) plain animation cache files")
                }
            }
        }
        Queue.concurrentBackgroundQueue().async {
            let (restored, removed) = drainPlainCacheQuarantines(rootPath: rootPath, into: lottieCachePath)
            if restored > 0 || removed > 0 {
                Logger.shared.log("MediaEncryption", "removed \(removed) plain animation cache files, kept \(restored) protected ones")
            }
        }
        Queue.concurrentBackgroundQueue().after(30.0, {
            let unreadable = MediaBoxContent.removeUnreadableFiles(inDirectory: wallpapersPath) + MediaBoxContent.removeUnreadableFiles(inDirectory: lottieCachePath)
            let encrypted = MediaBoxContent.encryptPlainFiles(inDirectory: wallpapersPath)
            if encrypted > 0 || unreadable > 0 {
                Logger.shared.log("MediaEncryption", "encrypted \(encrypted) cached wallpapers, removed \(unreadable) cached files sealed with a previous key")
            }
        })
    }

    func observeSharedAccounts(_ sharedContext: SharedAccountContext, rootPath: String) {
        observePushToTalk(sharedContext)
        #if DEBUG
        subscriptions.add(sharedContext.activeAccounts.start(next: { _ in LaunchTimeline.mark("sharedContext.activeAccounts") }))
        #endif
        subscriptions.add(followDeviceModel(sharedContext.activeAccounts, rename: renamed))
        let accounts = sharedContext.activeAccounts |> map { $0.accounts.map { $0.1 } }
        subscriptions.add((sharedAccountInfos(accountManager: sharedContext.accountManager, accounts: accounts) |> deliverOn(Queue())).start(next: { infos in
            storeAccountsData(rootPath: rootPath, accounts: infos)
        }))
    }

    func appearanceChanged() { appearance.set(true) }

    func observeSystemAppearance(_ sharedContext: SharedAccountContext) {
        let appearance = self.appearance
        let observation = Platform.current.application.observeAppearance {
            delay(0.1, closure: {
                forceUpdateStatusBarIconByDockTile(sharedContext: sharedContext)
                appearance.set(true)
            })
        }
        subscriptions.add(ActionDisposable { observation.cancel() })
    }

    private func observePushToTalk(_ sharedContext: SharedAccountContext) {
        let signal = combineLatest(queue: .mainQueue(), voiceCallSettings(sharedContext.accountManager), sharedContext.groupCallContext)
        subscriptions.add(signal.start(next: { [weak self] settings, activeCall in
            guard let window = self?.app?.window else { return }
            guard let pushToTalk = settings.pushToTalk, activeCall != nil else {
                window.isPushToTalkEquaivalent = nil
                return
            }
            window.isPushToTalkEquaivalent = { event in
                pushToTalk.keyCodes.contains(event.keyCode) && pushToTalk.modifierFlags.contains { $0.flag == event.modifierFlags.rawValue }
            }
        }))
    }

    func stopUpdater() { networkSettings.set(nil) }

    #if !APP_STORE
    func observeUpdater(_ postbox: Postbox, primary: AccountContext?) {
        let settings = postbox.preferencesView(keys: [PreferencesKeys.networkSettings]) |> delay(5, queue: .mainQueue()) |> deliverOnMainQueue
        networkSettings.set(settings.start(next: { [weak self, weak primary] view in
            guard let self else { return }
            let prefix = view.values[PreferencesKeys.networkSettings]?.get(NetworkSettings.self)?.applicationUpdateUrlPrefix
            setAppUpdaterBaseDomain(prefix.map { $0.contains("://") ? $0 : "https://" + $0 })
            if let primary {
                #if STABLE || BETA || DEBUG
                updater_resetWithUpdaterSource(.internal(context: primary))
                #else
                updater_resetWithUpdaterSource(.external(context: primary))
                #endif
            } else {
                self.resetUpdater()
            }
        }))
    }

    func resetUpdater() {
        #if STABLE
        if let context = app?.currentApplicationContext?.context {
            updater_resetWithUpdaterSource(.internal(context: context))
            return
        }
        #endif
        updater_resetWithUpdaterSource(.external(context: app?.currentApplicationContext?.context))
    }
    #endif
}

private func renamed(_ environment: MTApiEnvironment, _ deviceModel: String) -> MTApiEnvironment? {
    guard class_getInstanceVariable(MTApiEnvironment.self, "_deviceModelName") != nil else { return nil }
    let copy = environment.withUpdatedLangPackCode(environment.langPackCode)
    copy.setValue(deviceModel, forKey: "deviceModelName")
    let updated = copy.withUpdatedLangPackCode(copy.langPackCode)
    return updated.deviceModel == deviceModel ? updated : nil
}

private let plainCacheQuarantinePrefix = "lottie-animations-plain-"

private func quarantinePlainCacheDirectory(_ directory: String, rootPath: String) -> String? {
    let quarantine = rootPath + "/" + plainCacheQuarantinePrefix + UUID().uuidString
    guard rename(directory, quarantine) == 0 else {
        return nil
    }
    guard (try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: nil)) != nil else {
        return nil
    }
    return quarantine
}

private func drainPlainCacheQuarantines(rootPath: String, into directory: String) -> (restored: Int, removed: Int) {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: rootPath) else {
        return (0, 0)
    }
    var restored = 0
    var removed = 0
    for name in names where name.hasPrefix(plainCacheQuarantinePrefix) {
        let quarantine = rootPath + "/" + name
        for file in (try? FileManager.default.contentsOfDirectory(atPath: quarantine)) ?? [] where !file.hasPrefix(".") {
            let path = quarantine + "/" + file
            var info = stat()
            guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
                continue
            }
            if MediaBoxContent.isProtected(path: path), renamex_np(path, directory + "/" + file, UInt32(RENAME_EXCL)) == 0 {
                restored += 1
            } else if unlink(path) == 0 {
                removed += 1
            }
        }
        try? FileManager.default.removeItem(atPath: quarantine)
    }
    return (restored, removed)
}

private func removePlainCacheFiles(inDirectory directory: String) -> Int {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else {
        return 0
    }
    var removed = 0
    for name in names where !name.hasPrefix(".") {
        let path = directory + "/" + name
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, !MediaBoxContent.isProtected(path: path) else {
            continue
        }
        if unlink(path) == 0 {
            removed += 1
        }
    }
    return removed
}
