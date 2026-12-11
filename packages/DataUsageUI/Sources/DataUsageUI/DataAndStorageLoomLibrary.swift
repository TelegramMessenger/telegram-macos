import Cocoa
import BasicAlerts
import AppAnalytics
import FoundationUtils
import GraphCore
import InAppSettings
import FilePanelHooks
import FeatureNavigation
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

public func autodownloadDataSizeString(_ size: Int64) -> String {
    if size >= 1024 * 1024 * 1024 {
        let remainder = (size % (1024 * 1024 * 1024)) / (1024 * 1024 * 102)
        if remainder != 0 {
            return "\(size / (1024 * 1024 * 1024)),\(remainder) GB"
        } else {
            return "\(size / (1024 * 1024 * 1024)) GB"
        }
    } else if size >= 1024 * 1024 {
        let remainder = (size % (1024 * 1024)) / (1024 * 102)
        if size < 10 * 1024 * 1024 {
            return "\(size / (1024 * 1024)),\(remainder) MB"
        } else {
            return "\(size / (1024 * 1024)) MB"
        }
    } else if size >= 1024 {
        return "\(size / 1024) KB"
    } else {
        return "\(size) B"
    }
}

public enum AutomaticDownloadCategory {
    case photo
    case video
    case file
}

enum DataAndStorageLoomLibrary {
    static func usage(_ bytes: Int64?) -> String {
        guard let bytes, bytes > 1 * 1024 * 1024 else { return "" }
        return String.prettySized(with: bytes, round: true)
    }

    private static func categoryRecord(_ peers: AutomaticMediaDownloadCategoryPeers, kind: AutomaticDownloadCategory) -> Value {
        let size = kind == .photo ? nil : peers.fileSize.map { limit in
            autodownloadDataSizeString(Int64(limit == .max ? 1536 * 1024 * 1024 : limit))
        }
        return .record([
            "privateChats": .bool(peers.privateChats),
            "groups": .bool(peers.groupChats),
            "channels": .bool(peers.channels),
            "size": .string(size ?? ""),
        ])
    }

    private static func proxyKind(_ proxy: ProxySettings) -> String {
        guard let active = proxy.activeServer, proxy.enabled else { return "disabled" }
        switch active.connection {
        case .socks5: return "socks5"
        case .mtp: return "mtp"
        case .web: return "web"
        }
    }

    static func record(storage: Int64?, network: Int64?, settings: AutomaticMediaDownloadSettings, autoplay: AutoplayMediaPreferences, proxy: ProxySettings, content: ContentSettingsConfiguration?) -> Value {
        let categories = settings.categories
        return .record([
            "ready": .bool(true),
            "storage": .string(usage(storage)),
            "network": .string(usage(network)),
            "autoDownload": .bool(settings.automaticDownload),
            "photo": categoryRecord(categories.photo, kind: .photo),
            "video": categoryRecord(categories.video, kind: .video),
            "file": categoryRecord(categories.files, kind: .file),
            "resetEnabled": .bool(settings != AutomaticMediaDownloadSettings.defaultSettings.withUpdatedSaveFilesToDownloadFolder(settings.saveFilesToDownloadFolder)),
            "folder": .string(settings.downloadFolder),
            "autoSave": .bool(settings.saveFilesToDownloadFolder),
            "autoplayGifs": .bool(autoplay.gifs),
            "autoplayVideos": .bool(autoplay.videos),
            "proxy": .string(proxyKind(proxy)),
            "canSensitive": .bool(content?.canAdjustSensitiveContent ?? false),
            "sensitive": .bool(content?.sensitiveContentEnabled ?? false),
            "exportTitle": .string(FeatureNavigationHooks.shared.fullExportRowTitle()),
            "exportInfo": .string(FeatureNavigationHooks.shared.fullExportRowInfo()),
        ])
    }

    private final class AgeVerifyObserver: NSObject {
        let handler: () -> Void
        init(_ handler: @escaping () -> Void) {
            self.handler = handler
            super.init()
            NotificationCenter.default.addObserver(self, selector: #selector(fire), name: NSNotification.Name("external_age_verify"), object: nil)
        }
        @objc private func fire() {
            handler()
        }
        deinit {
            NotificationCenter.default.removeObserver(self)
        }
    }

    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.dataStorage])
        let postbox = context.account.postbox
        let usage = Promise<(Int64?, Int64?)>((nil, nil))
        let refreshUsage: () -> Void = {
            let totals = combineLatest(queue: .mainQueue(), context.engine.resources.collectStorageUsageStats(), accountNetworkUsageStats(account: context.account, reset: []))
                |> map { storage, network -> (Int64?, Int64?) in
                    (storage.totalStats.totalCount, network.totalCount)
                }
            usage.set(.single((nil, nil)) |> then(totals))
        }
        let content = Promise<ContentSettingsConfiguration?>()
        content.set(.single(nil) |> then(contentSettingsConfiguration(network: context.account.network) |> map(Optional.init)))
        let sensitiveDisposable = MetaDisposable()
        let updateSensitive: (Bool) -> Void = { value in
            _ = (content.get() |> take(1) |> deliverOnMainQueue).start(next: { settings in
                if var settings {
                    settings.sensitiveContentEnabled = value
                    content.set(.single(settings))
                }
            })
            sensitiveDisposable.set(updateRemoteContentSettingsConfiguration(postbox: postbox, network: context.account.network, sensitiveContentEnabled: value).start())
            context.contentConfig.sensitiveContentEnabled = true
        }
        let updateSettings: (@escaping (AutomaticMediaDownloadSettings) -> AutomaticMediaDownloadSettings) -> Void = { f in
            _ = updateMediaDownloadSettingsInteractively(postbox: postbox, f).start()
        }
        var lastUsage: (Int64?, Int64?) = (nil, nil)

        libraries.implementSource("dataStorage.state") { _, _, update in
            let observer = AgeVerifyObserver { updateSensitive(true) }
            let downloads = postbox.preferencesView(keys: [ApplicationSpecificPreferencesKeys.automaticMediaDownloadSettings]) |> map { view in
                view.values[ApplicationSpecificPreferencesKeys.automaticMediaDownloadSettings]?.get(AutomaticMediaDownloadSettings.self) ?? AutomaticMediaDownloadSettings.defaultSettings
            }
            let proxy = context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map { view in
                view.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? ProxySettings.defaultSettings
            }
            let signal = combineLatest(queue: .mainQueue(), usage.get(), downloads, autoplayMediaSettings(postbox: postbox), proxy, content.get())
            let disposable = signal.start(next: { usage, settings, autoplay, proxy, content in
                if usage.0 != nil || usage.1 != nil {
                    lastUsage = usage
                }
                update(record(storage: lastUsage.0, network: lastUsage.1, settings: settings, autoplay: autoplay, proxy: proxy, content: content))
            })
            return {
                disposable.dispose()
                sensitiveDisposable.dispose()
                _ = observer
            }
        }
        libraries.implementAction("dataStorage.refreshUsage") { _, _ in
            refreshUsage()
        }
        libraries.implementAction("dataStorage.open") { args, call in
            let navigation = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }?.navigationController ?? context.bindings.rootNavigation()
            switch args.first?.text {
            case "storage":
                LoomScreens.open("storage.usage", context: context, presentation: .push, navigation: navigation)
            case "network":
                LoomScreens.open("settings.network_usage", context: context, presentation: .push, navigation: navigation)
            case "proxy":
                let push: (ViewController) -> Void = { controller in
                    navigation.push(controller)
                }
                if let controller = LoomScreens.controller("proxy.list", context: context, native: ["pushController": push]) {
                    navigation.push(controller)
                }
            case "export":
                AppActions.perform(.featureShowFullExportModal, context, ())
            default:
                break
            }
        }
        libraries.implementAction("dataStorage.openCategory") { args, call in
            let navigation = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }?.navigationController ?? context.bindings.rootNavigation()
            let kind = args.first?.text ?? ""
            _ = (postbox.preferencesView(keys: [ApplicationSpecificPreferencesKeys.automaticMediaDownloadSettings]) |> take(1) |> deliverOnMainQueue).start(next: { view in
                let settings = view.values[ApplicationSpecificPreferencesKeys.automaticMediaDownloadSettings]?.get(AutomaticMediaDownloadSettings.self) ?? AutomaticMediaDownloadSettings.defaultSettings
                let category: AutomaticMediaDownloadCategoryPeers
                let title: String
                let apply: (AutomaticMediaDownloadCategories, AutomaticMediaDownloadCategoryPeers) -> AutomaticMediaDownloadCategories
                switch kind {
                case "photo":
                    category = settings.categories.photo; title = L.dataAndStorage.automaticDownloadPhoto; apply = { $0.withUpdatedPhoto($1) }
                case "video":
                    category = settings.categories.video; title = L.dataAndStorage.automaticDownloadVideo; apply = { $0.withUpdatedVideo($1) }
                case "file":
                    category = settings.categories.files; title = L.dataAndStorage.automaticDownloadFiles; apply = { $0.withUpdatedFiles($1) }
                default:
                    return
                }
                let updateCategory: (AutomaticMediaDownloadCategoryPeers) -> Void = { category in
                    updateSettings { $0.withUpdatedCategories(apply($0.categories, category)) }
                }
                if let controller = LoomScreens.controller(
                    "settings.auto_download",
                    context: context,
                    native: [
                        "category": category,
                        "isVideo": kind == "video",
                        "updateCategory": updateCategory,
                    ]
                ) as? LoomScreenController {
                    controller.titleText = title
                    navigation.push(controller)
                }
            })
        }
        libraries.implementAction("dataStorage.setAutoDownload") { args, _ in
            let enabled = args.first?.isTruthy ?? false
            updateSettings { $0.withUpdatedAutomaticDownload(enabled) }
        }
        libraries.implementAction("dataStorage.reset") { _, _ in
            updateSettings { AutomaticMediaDownloadSettings.defaultSettings.withUpdatedSaveFilesToDownloadFolder($0.saveFilesToDownloadFolder) }
        }
        libraries.implementAction("dataStorage.selectFolder") { _, _ in
            FeatureFilePanelsHooks.selectFolder(for: context.window, completion: { path in
                updateSettings { $0.withUpdatedDownloadFolder(path) }
            })
        }
        libraries.implementAction("dataStorage.setAutoSave") { args, _ in
            let enabled = args.first?.isTruthy ?? false
            updateSettings { $0.withUpdatedSaveFilesToDownloadFolder(enabled) }
        }
        libraries.implementAction("dataStorage.setAutoplayGifs") { args, _ in
            let enable = args.first?.isTruthy ?? false
            _ = updateAutoplayMediaSettingsInteractively(postbox: postbox, { $0.withUpdatedAutoplayGifs(enable) }).start()
            Analytics.shared.send(AnalyticsEvents.settingsChange(.dataAutoplayGifs(enable ? .enabled : .disabled)))
        }
        libraries.implementAction("dataStorage.setAutoplayVideos") { args, _ in
            let enable = args.first?.isTruthy ?? false
            _ = updateAutoplayMediaSettingsInteractively(postbox: postbox, { $0.withUpdatedAutoplayVideos(enable) }).start()
            Analytics.shared.send(AnalyticsEvents.settingsChange(.dataAutoplayVideos(enable ? .enabled : .disabled)))
        }
        libraries.implementAction("dataStorage.setSensitive") { args, _ in
            let value = args.first?.isTruthy ?? false
            guard value else {
                updateSensitive(false)
                return
            }
            if let last = FastSettings.lastAgeVerification, last + .day > Date().timeIntervalSince1970 {
                showModalText(for: context.window, text: L.dataAndStorage.verifyAgainError(stringForMediumDate(timestamp: Int32(last + .day))))
            } else if context.appConfiguration.getBoolValue("need_age_video_verification", orElse: false) {
                LoomScreens.open("account.verifyage", context: context, state: ["country": .string(context.appConfiguration.getStringValue("verify_age_country", orElse: ""))], presentation: .modal)
            } else {
                verifyAlert(for: context.window, header: L.dataAndStorage.sensitiveContentConfirmHeader, information: L.dataAndStorage.sensitiveContentConfirmText, ok: L.dataAndStorage.sensitiveContentConfirmOk, successHandler: { _ in
                    updateSensitive(true)
                })
            }
        }
        return libraries.merged(with: SpeechSettingsLoomLibrary.make(context: context))
    }
}
