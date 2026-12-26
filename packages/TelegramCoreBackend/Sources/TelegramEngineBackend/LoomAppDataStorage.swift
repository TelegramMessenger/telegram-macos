import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import PeerDisplayName
import Postbox
import SwiftSignalKit
import TelegramCore

package final class LoomDataStorageState {
    let usage = Promise<(Int64?, Int64?)>((nil, nil))
    let content = Promise<ContentSettingsConfiguration?>()
    let sensitiveDisposable = MetaDisposable()
    var lastUsage: (Int64?, Int64?) = (nil, nil)
    var contentLoaded = false
    package init() {}
    deinit { sensitiveDisposable.dispose() }
}

extension LoomAppDataAccountBackend {
    package func dataStorageState() -> AppDataSignal {
        let store = dataStorageStore
        if !store.contentLoaded {
            store.contentLoaded = true
            store.content.set(.single(nil) |> then(contentSettingsConfiguration(network: engine.account.network) |> map(Optional.init)))
        }
        let proxy: Signal<ProxySettings, NoError> = hooks.accountManager.map { manager in
            manager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map { view in
                view.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? ProxySettings.defaultSettings
            }
        } ?? .single(ProxySettings.defaultSettings)
        let downloadSettings = automaticDownloadSettings(postbox: engine.account.postbox)
        let autoplay = autoplayMediaSettings(postbox: engine.account.postbox)
        return Signal { [weak self] subscriber in
            let observer = NotificationCenter.default.addObserver(forName: NSNotification.Name("external_age_verify"), object: nil, queue: nil) { [weak self] _ in
                self?.updateDataSensitive(true)
            }
            let disposable = combineLatest(queue: .mainQueue(), store.usage.get(), downloadSettings, autoplay, proxy, store.content.get()).start(next: { usage, settings, autoplay, proxy, content in
                if usage.0 != nil || usage.1 != nil { store.lastUsage = usage }
                subscriber.putNext(LoomAppDataUpdate(Self.dataStorageRecord(storage: store.lastUsage.0, network: store.lastUsage.1, settings: settings, autoplay: autoplay, proxy: proxy, content: content)))
            })
            return ActionDisposable {
                disposable.dispose()
                NotificationCenter.default.removeObserver(observer)
            }
        }
    }

    func refreshDataStorageUsage() {
        let totals = combineLatest(queue: .mainQueue(), engine.resources.collectStorageUsageStats(), accountNetworkUsageStats(account: engine.account, reset: []))
            |> map { storage, network -> (Int64?, Int64?) in
                let storageBytes = storage.totalStats.categories.values.reduce(Int64(0)) { $0 + $1.size }
                let networkBytes = [network.generic.wifi, network.image.wifi, network.video.wifi, network.audio.wifi, network.file.wifi].reduce(Int64(0)) { $0 + $1.incoming + $1.outgoing }
                return (storageBytes, networkBytes)
            }
        dataStorageStore.usage.set(.single((nil, nil)) |> then(totals))
    }

    package func dataStorageAction(_ requestAction: LoomActionRequest) {
        switch requestAction.fields {
        case .refreshDataStorageUsage: refreshDataStorageUsage()
        case .setAutoDownload(let on):
            _ = updateMediaDownloadSettingsInteractively(postbox: engine.account.postbox) { $0.withUpdatedAutomaticDownload(on) }.startStandalone()
        case .resetAutoDownload:
            _ = updateMediaDownloadSettingsInteractively(postbox: engine.account.postbox) { $0.withDefaultAutomaticDownload() }.startStandalone()
        case .setDownloadFolder(let path):
            _ = updateMediaDownloadSettingsInteractively(postbox: engine.account.postbox) { $0.withUpdatedDownloadFolder(path) }.startStandalone()
        case .setAutoplayGifs(let on):
            _ = updateAutoplayMediaSettingsInteractively(postbox: engine.account.postbox) { $0.withUpdatedAutoplayGifs(on) }.startStandalone()
        case .setAutoplayVideos(let on):
            _ = updateAutoplayMediaSettingsInteractively(postbox: engine.account.postbox) { $0.withUpdatedAutoplayVideos(on) }.startStandalone()
        default: break
        }
    }

    package func storageCacheSettingAction(_ requestAction: LoomActionRequest) {
        guard let manager = hooks.accountManager else { return }
        let categories: [String: CacheStorageSettings.PeerStorageCategory] = ["privateChats": .privateChats, "groups": .groups, "channels": .channels, "stories": .stories]
        _ = updateCacheStorageSettingsInteractively(accountManager: manager) { current in
            var next = current
            if case let .storageUsageLimit(gb) = requestAction.fields { next.defaultCacheStorageLimitGigabytes = Int32(gb) }
            else if case let .storageUsageKeepMedia(key, sec) = requestAction.fields, let cat = categories[key] { next.categoryStorageTimeout[cat] = Int32(sec) }
            return next
        }.startStandalone()
    }

    package func setDataSensitive(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        guard case .setDataSensitive(let inputOn, let inputConfirmed) = requestWrite.fields else { return }
        let value = inputOn, confirmed = (inputConfirmed ?? false)
        guard value else {
            updateDataSensitive(false)
            return call.reply(["kind": "done"])
        }
        if confirmed {
            updateDataSensitive(true)
            return call.reply(["kind": "done"])
        }
        if let last = FastSettings.lastAgeVerification, last + 86400 > Date().timeIntervalSince1970 {
            return call.reply(["kind": "verifyAgain", "until": .int(Int(last + 86400)), "now": .int(Int(Date().timeIntervalSince1970))])
        }
        call.waiveTimeout()
        call.onCancel((engine.data.get(EngineItem.Configuration.App()) |> deliverOnMainQueue).start(next: { config in
            if config.data?["need_age_video_verification"] as? Bool == true {
                call.reply(["kind": "verify", "country": .string(config.data?["verify_age_country"] as? String ?? "")])
            } else {
                call.reply(["kind": "confirm"])
            }
        }).dispose)
    }

    private func updateDataSensitive(_ value: Bool) {
        let store = dataStorageStore
        _ = (store.content.get() |> take(1) |> deliverOnMainQueue).startStandalone(next: { settings in
            if var settings {
                settings.sensitiveContentEnabled = value
                store.content.set(.single(settings))
            }
        })
        store.sensitiveDisposable.set(updateRemoteContentSettingsConfiguration(postbox: engine.account.postbox, network: engine.account.network, sensitiveContentEnabled: value).start())
    }

    private static func dataStorageRecord(storage: Int64?, network: Int64?, settings: AutomaticMediaDownloadSettings, autoplay: AutoplayMediaPreferences, proxy: ProxySettings, content: ContentSettingsConfiguration?) -> Value {
        func category(_ peers: AutomaticMediaDownloadCategoryPeers, size: Bool) -> Value {
            ["privateChats": .bool(peers.privateChats), "groups": .bool(peers.groupChats), "channels": .bool(peers.channels),
             "fileSize": size ? peers.fileSize.map { .int(Int($0)) } ?? .null : .null]
        }
        let proxyKind: String = if let active = proxy.activeServer, proxy.enabled {
            switch active.connection { case .socks5: "socks5" case .mtp: "mtp" case .web: "web" }
        } else { "disabled" }
        let categories = settings.categories
        return [
            "ready": true, "storage": storage.map { .int(Int($0)) } ?? .null, "network": network.map { .int(Int($0)) } ?? .null,
            "autoDownload": .bool(settings.automaticDownload), "photo": category(categories.photo, size: false),
            "video": category(categories.video, size: true), "file": category(categories.files, size: true),
            "resetEnabled": .bool(settings != settings.withDefaultAutomaticDownload()), "folder": .string(settings.downloadFolder),
            "autoplayGifs": .bool(autoplay.gifs), "autoplayVideos": .bool(autoplay.videos), "proxy": .string(proxyKind),
            "canSensitive": .bool(content?.canAdjustSensitiveContent ?? false), "sensitive": .bool(content?.sensitiveContentEnabled ?? false),
        ]
    }

    func storageExceptions(_ records: LoomAppDataRecords) -> AppDataSignal {
        let postbox = engine.account.postbox, key: PostboxViewKey = .preferences(keys: Set([PreferencesKeys.accountSpecificCacheStorageSettings]))
        let exceptions = postbox.combinedView(keys: [key]) |> map { views -> AccountSpecificCacheStorageSettings in
            (views.views[key] as? PreferencesView)?.values[PreferencesKeys.accountSpecificCacheStorageSettings]?.get(AccountSpecificCacheStorageSettings.self) ?? .defaultSettings
        } |> mapToSignal { settings in
            postbox.transaction { transaction in
                settings.peerStorageTimeoutExceptions.compactMap { value in transaction.getPeer(value.key).map { (EnginePeer($0), value.value) } }
            }
        }
        return combineLatest(exceptions, hooks.visibility) |> map { exceptions, visibility in
            let shown = exceptions.filter { visibility.isVisible($0.0.id) }
            return LoomAppDataUpdate(["ready": true, "items": .list(shown.map { peer, timeout in
                var kind = ""
                switch peer {
                case .user: kind = "user"
                case .legacyGroup: kind = "group"
                case let .channel(value): if case .group = value.info { kind = "group" } else { kind = "channel" }
                default: break
                }
                return records.namedPeer(peer, id: peer.id.toInt64(), fields: ["kind": .string(kind), "timeout": .int(Int(timeout))])
            })], native: shown.map { $0.0._asPeer() })
        }
    }
    package func storageAction(_ requestAction: LoomActionRequest) {
        let ids: [PeerId]
        switch requestAction.fields {
        case .setStorageExceptionTimeout(let key, _): ids = Int64(key).map { [PeerId($0)] } ?? []
        case .addStorageExceptions(let values), .removeStorageExceptions(let values): ids = values.compactMap { Int64($0.text).map(PeerId.init) }
        default: return
        }
        _ = updateAccountSpecificCacheStorageSettingsInteractively(postbox: engine.account.postbox) { current in
            var settings = current
            switch requestAction.fields {
            case .setStorageExceptionTimeout(_, let inputSeconds):
                guard let id = ids.first, let index = settings.peerStorageTimeoutExceptions.firstIndex(where: { $0.key == id }) else { break }
                settings.peerStorageTimeoutExceptions[index] = .init(key: id, value: Int32(clamping: inputSeconds))
            case .removeStorageExceptions: settings.peerStorageTimeoutExceptions.removeAll { ids.contains($0.key) }
            default:
                for id in ids {
                    if let index = settings.peerStorageTimeoutExceptions.firstIndex(where: { $0.key == id }) {
                        settings.peerStorageTimeoutExceptions[index] = .init(key: id, value: .max)
                    } else { settings.peerStorageTimeoutExceptions.insert(.init(key: id, value: .max), at: 0) }
                }
            }
            return settings
        }.startStandalone()
    }
}
