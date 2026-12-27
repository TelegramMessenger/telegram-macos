import Foundation
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMediaImages
import TelegramUtils

final class DataStoragePage: LoomBoundLibrary, LoomPageBackend {
    private static var lastUsage: [PeerId: (storage: Int64?, network: Int64?)] = [:]

    private let context: any AccountContextProtocol
    private let usage = Promise<(storage: Int64?, network: Int64?)>(), content = Promise<ContentSettingsConfiguration>()
    private var ageVerified: NSObjectProtocol?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
        usage.set(.single(Self.lastUsage[context.peerId] ?? (nil, nil)))
        ageVerified = NotificationCenter.default.addObserver(forName: NSNotification.Name("external_age_verify"), object: nil, queue: nil) { [weak self] _ in self?.showSensitive(true) }
    }
    deinit { ageVerified.map(NotificationCenter.default.removeObserver) }

    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("page") { self } }

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        let updates: Signal<LoomAppDataUpdate, NoError>
        switch read.fields {
        case .dataStorage: updates = state
        case let .downloadSettings(kind): updates = download(kind)
        case .storageExceptions: updates = exceptions(backend.hooks.visibility)
        default: return nil
        }
        return (updates |> deliverOnMainQueue).start(next: emit).dispose
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case .refreshDataStorageUsage: refreshUsage()
        case let .setAutoDownload(on): updateDownloads { $0.withUpdatedAutomaticDownload(on) }
        case .resetAutoDownload: updateDownloads { $0.withDefaultAutomaticDownload() }
        case let .setDownloadFolder(path): updateDownloads { $0.withUpdatedDownloadFolder(path) }
        case let .toggleDownload(kind, field):
            updateDownloads(kind) {
                field == "privateChats" ? $0.withUpdatedPrivateChats(!$0.privateChats) : field == "groupChats" ? $0.withUpdatedGroupChats(!$0.groupChats) : $0.withUpdatedChannels(!$0.channels)
            }
        case let .setDownloadSize(kind, bytes): updateDownloads(kind) { $0.withUpdatedSizeLimit(Int32(clamping: bytes)) }
        case let .setAutoplayGifs(on): updateAutoplay { $0.withUpdatedAutoplayGifs(on) }
        case let .setAutoplayVideos(on): updateAutoplay { $0.withUpdatedAutoplayVideos(on) }
        case let .setPreload(on): updateAutoplay { $0.withUpdatedAutoplayPreloadVideos(on) }
        case let .setStorageExceptionTimeout(id, seconds):
            updateExceptions([id]) { list, ids in
                for index in list.indices where ids.contains(list[index].key) { list[index] = .init(key: list[index].key, value: Int32(clamping: seconds)) }
            }
        case let .removeStorageExceptions(ids): updateExceptions(ids.map(\.text)) { list, ids in list.removeAll { ids.contains($0.key) } }
        case let .addStorageExceptions(ids):
            updateExceptions(ids.map(\.text)) { list, ids in
                for id in ids {
                    if let index = list.firstIndex(where: { $0.key == id }) { list[index] = .init(key: id, value: .max) } else { list.insert(.init(key: id, value: .max), at: 0) }
                }
            }
        default: return false
        }
        return true
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        if case let .setDataSensitive(on, confirmed) = write.fields, !on || confirmed == true { showSensitive(on) }
        return false
    }

    private func showSensitive(_ on: Bool) {
        context.contentConfig.sensitiveContentEnabled = on
        content.set(.single(context.contentConfig))
    }

    private func refreshUsage() {
        usage.set(combineLatest(queue: .mainQueue(), context.engine.resources.collectStorageUsageStats(), accountNetworkUsageStats(account: context.account, reset: [])) |> map { [id = context.peerId] storage, network in
            let wifi = [network.generic.wifi, network.image.wifi, network.video.wifi, network.audio.wifi, network.file.wifi]
            let usage = (storage: storage.totalStats.categories.values.reduce(0) { $0 + $1.size }, network: wifi.reduce(0) { $0 + $1.incoming + $1.outgoing })
            Self.lastUsage[id] = usage
            return usage
        })
    }

    private func updateDownloads(_ change: @escaping (AutomaticMediaDownloadSettings) -> AutomaticMediaDownloadSettings) {
        _ = updateMediaDownloadSettingsInteractively(postbox: context.account.postbox, change).startStandalone()
    }

    private func updateDownloads(_ kind: String, _ change: @escaping (AutomaticMediaDownloadCategoryPeers) -> AutomaticMediaDownloadCategoryPeers) {
        updateDownloads { settings in
            let categories = settings.categories
            switch kind {
            case "video": return settings.withUpdatedCategories(categories.withUpdatedVideo(change(categories.video)))
            case "file": return settings.withUpdatedCategories(categories.withUpdatedFiles(change(categories.files)))
            default: return settings.withUpdatedCategories(categories.withUpdatedPhoto(change(categories.photo)))
            }
        }
    }

    private func updateAutoplay(_ change: @escaping (AutoplayMediaPreferences) -> AutoplayMediaPreferences) {
        _ = updateAutoplayMediaSettingsInteractively(postbox: context.account.postbox, change).startStandalone()
    }

    private func updateExceptions(_ ids: [String], _ change: @escaping (inout [AccountSpecificCacheStorageSettings.Value], [PeerId]) -> Void) {
        let ids = ids.compactMap { Int64($0).map(PeerId.init) }
        _ = updateAccountSpecificCacheStorageSettingsInteractively(postbox: context.account.postbox) { settings in
            var settings = settings
            change(&settings.peerStorageTimeoutExceptions, ids)
            return settings
        }.startStandalone()
    }

    private static func int<T: BinaryInteger>(_ value: T?) -> Value { value.map { .int(Int($0)) } ?? .null }

    private var state: Signal<LoomAppDataUpdate, NoError> {
        let postbox = context.account.postbox
        content.set(.single(context.contentConfig) |> then(contentSettingsConfiguration(network: context.account.network)))
        let proxy = context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map { $0.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? .defaultSettings }
        return combineLatest(queue: .mainQueue(), usage.get(), automaticDownloadSettings(postbox: postbox), autoplayMediaSettings(postbox: postbox), proxy, content.get()) |> map { usage, settings, autoplay, proxy, content in
            func category(_ peers: AutomaticMediaDownloadCategoryPeers, size: Bool = true) -> Value {
                ["privateChats": .bool(peers.privateChats), "groups": .bool(peers.groupChats), "channels": .bool(peers.channels), "fileSize": size ? Self.int(peers.fileSize) : .null]
            }
            let proxyKind = switch proxy.effectiveActiveServer?.connection { case .socks5: "socks5" case .mtp: "mtp" case .web: "web" case nil: "disabled" }
            return LoomAppDataUpdate([
                "ready": true, "storage": Self.int(usage.storage), "network": Self.int(usage.network), "autoDownload": .bool(settings.automaticDownload),
                "photo": category(settings.categories.photo, size: false), "video": category(settings.categories.video), "file": category(settings.categories.files),
                "resetEnabled": .bool(settings != settings.withDefaultAutomaticDownload()), "folder": .string(settings.downloadFolder),
                "autoplayGifs": .bool(autoplay.gifs), "autoplayVideos": .bool(autoplay.videos), "proxy": .string(proxyKind),
                "canSensitive": .bool(content.canAdjustSensitiveContent), "sensitive": .bool(content.sensitiveContentEnabled),
            ])
        }
    }

    private func download(_ kind: String) -> Signal<LoomAppDataUpdate, NoError> {
        let postbox = context.account.postbox
        return combineLatest(automaticDownloadSettings(postbox: postbox), autoplayMediaSettings(postbox: postbox)) |> map { settings, autoplay in
            let categories = settings.categories, peers = switch kind { case "video": categories.video case "file": categories.files default: categories.photo }
            return LoomAppDataUpdate(["ready": true, "privateChats": .bool(peers.privateChats), "groupChats": .bool(peers.groupChats), "channels": .bool(peers.channels),
                                      "fileSize": Self.int(peers.fileSize), "preload": .bool(autoplay.preloadVideos)])
        }
    }

    private func exceptions(_ visibility: Signal<LoomTelegramReadVisibility, NoError>) -> Signal<LoomAppDataUpdate, NoError> {
        let data = context.engine.data
        let peers = data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.accountSpecificCacheStorageSettings)) |> mapToSignal { entry in
            let exceptions = (entry?.get(AccountSpecificCacheStorageSettings.self) ?? .defaultSettings).peerStorageTimeoutExceptions
            return data.get(EngineDataMap(exceptions.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0.key) })) |> map { peers in exceptions.compactMap { item in peers[item.key].flatMap { $0 }.map { ($0, item.value) } } }
        }
        return combineLatest(peers, visibility) |> map { [own = context.peerId] peers, visibility in
            let shown = peers.filter { visibility.isVisible($0.0.id) }
            return LoomAppDataUpdate(["ready": true, "items": .list(shown.map { peer, timeout in
                var item = peer.id == own ? ["title": .string(peer._asPeer().chatTitle(for: own))] : LoomPeerRecord.name(peer)
                let kind = switch peer {
                case .user: "user"
                case .legacyGroup: "group"
                case let .channel(channel): if case .group = channel.info { "group" } else { "channel" }
                default: ""
                }
                (item["id"], item["avatar"], item["kind"], item["timeout"]) = (.string(String(peer.id.toInt64())), .string(LoomPeerAvatars.savedLookName(peer.id, accountPeerId: own)), .string(kind), .int(Int(timeout)))
                return .record(item)
            })], native: shown.map { $0.0._asPeer() })
        }
    }
}
