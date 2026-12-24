import ApiCredentials
import ChatListUI
import ColorPalette
import InputDataUI
import NetworkPrimitives
import LoomUI
import Foundation
import Postbox
import SettingsUI
import SwiftSignalKit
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
        TelegramSkins.shared.persistTheme = nil
        TelegramSkins.shared.prepareAppearance = nil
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
                           localization: LaunchLocalization, rootPath: String, window: PlatformWindow & PlatformAppearanceWindow) {
        let themeSettings = launchTheme.settings, launch = TelegramSkins.shared.resolve(launchTheme.settings)
        LoomSkinHost.unskinned = launch.skinned ? skinBaseColors(themeSettings.palette) : nil
        let backingProperties = ValuePromise<CGFloat>(System.backingScale, ignoreRepeated: true)
        var previous = launch.settings.withUpdatedPalette(theme.colors), inputs = (themeSettings, System.backingScale), revision = 0
        var applied = (System.backingScale, ThemeIconRoles.generation, MessageBubbleStyle.generation)
        var initialTheme: LaunchThemeSettings? = launchTheme
        let themeKey = ApplicationSharedPreferencesKeys.themeSettings
        let liveTheme = accountManager.sharedData(keys: [themeKey]) |> map { view in
            LaunchThemeSettings.resolve(view.entries[themeKey], initial: &initialTheme)
        }
        TelegramSkins.shared.persistTheme = { id, dark in
            _ = updateThemeInteractivetly(accountManager: accountManager) {
                $0.skin?.id == id ? $0 : $0.applyingSkin(id, dark: dark)
            }.start()
        }
        if themeSettings.skin != nil || launch.skinned { TelegramSkins.shared.syncTheme() }
        let themeInputs = resolvedThemeInputs(settings: liveTheme, backingScale: backingProperties.get(), systemColors: systemThemeColorsSignal())
        weak var owner = self
        func display(_ next: TelegramPresentationTheme, settings: ThemePaletteSettings, scale: CGFloat, base: ColorPalette?, switching: Bool) {
            guard let app = owner?.app else { return }
            let chat = previous.bubbled != settings.bubbled
            let animated = !switching && (chat || previous.fontSize == settings.fontSize && previous.palette != settings.palette
                || previous.cloudTheme?.id != settings.cloudTheme?.id || previous.palette.isDark != settings.palette.isDark
                || previous.contentFilter != settings.contentFilter || previous.fontFamily != settings.fontFamily)
            previous = settings
            LoomSkinHost.unskinned = base.map(skinBaseColors)
            let assets = (scale, ThemeIconRoles.generation, MessageBubbleStyle.generation)
            if switching, applied == assets, theme.isEqual(next) { return }
            applied = assets
            func apply(_ target: PlatformAppearanceWindow) { telegramUpdateTheme(next, window: target, animated: animated, chatStyleChanged: !switching && chat) }
            let commit = {
                if app.currentApplicationContext == nil { return apply(window) }
                app.enumerateApplicationContexts { apply($0.context.window); $0.applyNewTheme() }
                app.supportAccountContextValue?.enumerateExternalChatContext { apply($0.window) }
            }
            if animated { LoomView.replaceAppearance(commit) } else { commit() }
        }
        func refresh() {
            let (stored, scale) = inputs
            let (settings, skinned) = TelegramSkins.shared.resolve(stored)
            revision &+= 1
            guard previous.palette != settings.palette || previous.bubbled != settings.bubbled || previous.wallpaper != settings.wallpaper ||
                  previous.fontSize != settings.fontSize || previous.cloudTheme != settings.cloudTheme || previous.contentFilter != settings.contentFilter ||
                  previous.fontFamily != settings.fontFamily || applied != (scale, ThemeIconRoles.generation, MessageBubbleStyle.generation) else { return }
            resourcesQueue.async { [version = revision] in
                let next = updateTheme(with: settings, resolvedSystemPalette: settings.palette, scaleFactor: scale)
                DispatchQueue.main.async {
                    if revision == version { display(next, settings: settings, scale: scale, base: skinned ? stored.palette : nil, switching: false) }
                }
            }
        }
        subscriptions.add(themeInputs.start(next: { inputs = $0; refresh() }))
        observe(.default, LoomSkinHost.changed) { if !LoomView.isReplacingAppearance { refresh() } }
        TelegramSkins.shared.prepareAppearance = { runtime, ready in
            let (stored, scale) = inputs
            resourcesQueue.async { [version = revision] in
                let (settings, skinned) = TelegramSkins.resolve(stored, for: runtime)
                let next = updateTheme(with: settings, resolvedSystemPalette: settings.palette, scaleFactor: scale)
                DispatchQueue.main.async {
                    ready(skinned, { version == revision }) {
                        revision &+= 1
                        let prepared = next.withIcons(generateIcons(from: next.colors, bubbled: next.bubbled))
                        display(prepared, settings: settings, scale: scale, base: skinned ? stored.palette : nil, switching: true)
                    }
                }
            }
        }
        observe(.default, Platform.current.application.notification(.windowDidChangeBacking), object: window) {
            System.updateScaleFactor(window.backingScaleFactor)
            backingProperties.set(System.backingScale)
        }
        let delayedTick = Signal<Void, NoError>.single(()) |> delay(60, queue: .mainQueue())
        let autoNightSignal = automaticThemeUpdates(preferences: autoNightSettings(accountManager: accountManager), appearanceChanges: appearance.get(), ticks: delayedTick |> restart)
        subscriptions.add(autoNightSignal.start(next: { preference in
            var isEnabled: Bool
            var isDark: Bool = false
            if let schedule = preference.schedule {
                isEnabled = true
                switch schedule {
                case let .sunrise(latitude, longitude, _):
                    let now = Date()
                    let timeZone = TimeZone.current
                    if let sun = SunTimes(date: now, timeZone: timeZone, latitude: latitude, longitude: longitude) {
                        isDark = isSolarNight(at: now, sunrise: sun.sunrise, sunset: sun.sunset, timeZone: timeZone)
                    } else {
                        isDark = false
                    }
                case let .timeSensitive(from, to):
                    var now = time_t(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
                    var timeinfoNow: tm = tm()
                    localtime_r(&now, &timeinfoNow)
                    let hour = timeinfoNow.tm_hour
                    isDark = from <= to ? hour >= from && hour < to : hour >= from || hour < to
                }
            } else if preference.systemBased {
                isEnabled = true
                if #available(macOS 10.14, *) { isDark = Platform.current.application.effectiveAppearance == .dark }
            } else {
                isEnabled = false
            }
            _ = updateThemeInteractivetly(accountManager: accountManager, f: { settings -> ThemePaletteSettings in
                var settings = settings
                if isEnabled {
                    settings = settings.withUpdatedToDefault(dark: isDark)
                    if isDark && settings.skin?.selected != true {
                        if let theme = preference.theme.cloud {
                            settings = settings.withUpdatedCloudTheme(theme.cloud).withUpdatedPalette(theme.palette).updateWallpaper { current in
                                return ThemeWallpaper(wallpaper: theme.wallpaper.wallpaper, associated: theme.wallpaper)
                            }
                        } else {
                            settings = settings.withUpdatedPalette(preference.theme.local.palette).withUpdatedCloudTheme(nil).installDefaultWallpaper().installDefaultAccent()
                        }
                    }
                }
                return settings
            }).start()
        }))
        let appliedLocalization = AppliedLocalization(localization)
        let storedLocalization = accountManager.sharedData(keys: [SharedDataKeys.localizationSettings]) |> map { view -> (PreferencesEntry, LocalizationEntryFingerprint)? in
            guard let entry = view.entries[SharedDataKeys.localizationSettings] else {
                return nil
            }
            return (entry, LocalizationEntryFingerprint(entry))
        }
        subscriptions.add((storedLocalization |> deliverOnMainQueue).start(next: { [weak self] value in
            if let (entry, fingerprint) = value, let settings = appliedLocalization.update(entry, fingerprint: fingerprint) {
                self?.app?.applyLaunchLocalization(PreparedUILocalization(settings), rootPath: rootPath)
            }
        }))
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

    func observeSharedAccounts(_ sharedContext: SharedAccountContext, systemDeviceModel: String, rootPath: String) {
        observePushToTalk(sharedContext)
        let deviceModel: Signal<String, NoError> = Signal { subscriber in
            subscriber.putNext(ApiEnvironment.customDeviceModel ?? systemDeviceModel)
            let observer = NotificationCenter.default.addObserver(forName: ApiEnvironment.deviceModelDidChange, object: nil, queue: nil, using: { _ in
                subscriber.putNext(ApiEnvironment.customDeviceModel ?? systemDeviceModel)
            })
            return ActionDisposable {
                NotificationCenter.default.removeObserver(observer)
            }
        }
        subscriptions.add(combineLatest(sharedContext.activeAccounts, deviceModel).start(next: { accounts, deviceModel in
            #if DEBUG
            LaunchTimeline.mark("sharedContext.activeAccounts")
            #endif
            for (_, account, _) in accounts.accounts {
                updateDeviceModel(account.network, deviceModel)
            }
            if let auth = accounts.currentAuth {
                updateDeviceModel(auth.network, deviceModel)
            }
        }))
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

    func observePresence(_ application: SharedApplicationContext, update: @escaping () -> Void) {
        application.sharedWakeupManager.onSleepValueUpdated = { _ in update() }
        let timer = SwiftSignalKit.Timer(timeout: 5, repeat: true, completion: update, queue: .mainQueue())
        subscriptions.add(ActionDisposable { [weak application] in
            timer.invalidate()
            application?.sharedWakeupManager.onSleepValueUpdated = nil
            application?.notificationManager.didUpdateLocked = nil
        })
        timer.start()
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

private func updateDeviceModel(_ network: Network, _ deviceModel: String) {
    guard class_getInstanceVariable(MTApiEnvironment.self, "_deviceModelName") != nil else {
        return
    }
    network.context.updateApiEnvironment { current in
        guard let current = current, current.deviceModel != deviceModel else {
            return nil
        }
        let copy = current.withUpdatedLangPackCode(current.langPackCode)
        copy.setValue(deviceModel, forKey: "deviceModelName")
        let updated = copy.withUpdatedLangPackCode(copy.langPackCode)
        return updated.deviceModel == deviceModel ? updated : nil
    }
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

private func skinBaseColors(_ palette: ColorPalette) -> (LoomUIContext) -> LoomUIContext {
    let style = LoomThemeStyle(colors: LoomTheme.telegram(palette, nextIcon: nil).colors)
    return { context in
        var context = context
        style.apply(to: &context.theme)
        return context
    }
}
