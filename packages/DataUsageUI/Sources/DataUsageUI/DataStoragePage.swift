import Foundation
import InAppSettings
import InputDataUI
import LoomApp
import LoomTelegramAPI
import OnDeviceSpeech
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMediaImages
import TelegramUtils

func storageTimeoutExceptions(_ data: TelegramEngine.EngineData) -> Signal<[(EnginePeer, Int32)], NoError> {
    data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.accountSpecificCacheStorageSettings)) |> mapToSignal { entry in
        let exceptions = (entry?.get(AccountSpecificCacheStorageSettings.self) ?? .defaultSettings).peerStorageTimeoutExceptions
        return data.get(EngineDataMap(exceptions.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0.key) })) |> map { peers in
            exceptions.compactMap { item in peers[item.key].flatMap { $0 }.map { ($0, item.value) } }
        }
    }
}

protocol SpeechControls: AnyObject {
    func settings() -> Signal<SpeechSettingsSnapshot, NoError>
    func refresh()
    func setSelection(autoDetect: Bool, languages: [String])
    func setVariant(language: String, code: String)
    func setTranscribesWhileRecording(_ value: Bool)
    func setLocalTranscription(onDevice: Bool, isPremium: Bool)
    func download(language: String)
    func pause(language: String)
    func deleteModels()
}
extension SpeechModels: SpeechControls {}

final class DataStoragePage: LoomAppDataHost, LoomBoundLibrary, LoomPageBackend {
    private let resets = ValuePromise<Int>(0, ignoreRepeated: true)
    private var resetCount = 0
    var speech: any SpeechControls = SpeechModels.shared
    private static var lastUsage: [EnginePeer.Id: (storage: Int64?, network: Int64?)] = [:]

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

    func attach(_ screen: LoomScreenController) { for key in ["page", "transcription"] { _ = screen.hostObject(key) { self } } }

    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        guard case .speech = request.fields else { return {} }
        return (speech.settings() |> map(Self.speechRecord) |> deliverOnMainQueue).start(next: update).dispose
    }

    func perform(_ request: LoomActionRequest, call _: LoomCall) {
        switch request.fields {
        case .refreshSpeech: speech.refresh()
        case let .setSpeechSelection(autoDetect, languages): speech.setSelection(autoDetect: autoDetect, languages: languages)
        case let .setSpeechVariant(language, code): speech.setVariant(language: language, code: code)
        case let .setSpeechLiveText(isOn): speech.setTranscribesWhileRecording(isOn)
        case let .setSpeechLocalTranscription(onDevice, isPremium): speech.setLocalTranscription(onDevice: onDevice, isPremium: isPremium)
        case let .downloadSpeechModel(language): speech.download(language: language)
        case let .pauseSpeechModel(language): speech.pause(language: language)
        case .deleteSpeechModels: speech.deleteModels()
        default: break
        }
    }

    private static func speechRecord(_ speech: SpeechSettingsSnapshot) -> Value {
        let languages = speech.languages.map { language in
            let (state, progress): (String, Double) = switch language.state {
            case .notDownloaded: ("notDownloaded", 0)
            case let .downloading(value): ("downloading", value)
            case let .paused(value): ("paused", value)
            case .downloaded: ("downloaded", 1)
            case .updateAvailable: ("updateAvailable", 0)
            }
            return LoomAppData.speechLanguage(language: language.language, bytes: language.bytes, state: state, progress: progress, modelDownloading: language.modelDownloading, downloadGivenUp: language.downloadGivenUp, variants: language.variants)
        }
        return LoomAppData.appSpeech(ready: true, available: speech.available, autoDetect: speech.autoDetect, enabledLanguages: speech.enabledLanguages,
            picked: LoomRecord(speech.variants.mapValues(Value.string)), liveText: speech.liveText, localTranscriptionPremium: speech.localTranscriptionPremium,
            localTranscriptionFree: speech.localTranscriptionFree, hasDownloads: speech.hasDownloads, languages: languages)
    }

    static func networkUsage(since: Int32, wifi: [(String, NetworkUsageStatsDirectionsEntry)]) -> Value {
        ["ready": true, "since": .int(Int(since)),
            "items": .list(wifi.map { id, bytes in .record(["id": .string(id), "incoming": .int(Int(bytes.incoming)), "outgoing": .int(Int(bytes.outgoing))]) })]
    }

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        let updates: Signal<LoomAppDataUpdate, NoError>
        switch read.fields {
        case .dataStorage: updates = state
        case let .downloadSettings(kind): updates = download(kind)
        case .storageExceptions: updates = exceptions(backend.hooks.visibility)
        case .networkUsage:
            (resetCount, _) = (0, resets.set(0))
            updates = resets.get() |> mapToSignal { [account = context.account] in accountNetworkUsageStats(account: account, reset: $0 > 0 ? [.wifi, .cellular] : []) }
            |> map { stats in
                LoomAppDataUpdate(Self.networkUsage(since: stats.resetWifiTimestamp, wifi: [
                    ("messages", stats.generic.wifi), ("photos", stats.image.wifi), ("videos", stats.video.wifi), ("audio", stats.audio.wifi), ("files", stats.file.wifi), ("stickers", stats.sticker.wifi), ("voice", stats.voiceMessage.wifi), ("calls", stats.call.wifi)]))
            }
        default: return nil
        }
        return (updates |> deliverOnMainQueue).start(next: emit).dispose
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case .refreshDataStorageUsage: refreshUsage()
        case .resetNetworkUsage:
            resetCount += 1
            resets.set(resetCount)
        case let .setAutoDownload(on): updateDownloads { $0.with(\.automaticDownload, on) }
        case .resetAutoDownload: updateDownloads { $0.withDefaultAutomaticDownload() }
        case let .setDownloadFolder(path): updateDownloads { $0.with(\.downloadFolder, path) }
        case let .toggleDownload(kind, field):
            updateDownloads(kind) {
                field == "privateChats" ? $0.with(\.privateChats, !$0.privateChats) : field == "groupChats" ? $0.with(\.groupChats, !$0.groupChats) : $0.with(\.channels, !$0.channels)
            }
        case let .setDownloadSize(kind, bytes): updateDownloads(kind) { $0.with(\.fileSize, Int32(clamping: bytes)) }
        case let .setAutoplayGifs(on): updateAutoplay { $0.with(\.gifs, on) }
        case let .setAutoplayVideos(on): updateAutoplay { $0.with(\.videos, on) }
        case let .setPreload(on): updateAutoplay { $0.with(\.preloadVideos, on) }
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
        guard case let .setDataSensitive(on, confirmed) = write.fields, !on || confirmed == true else { return false }
        call.waiveTimeout()
        _ = (backend.setSensitiveContent(on) |> deliverOnMainQueue).startStandalone(next: { [weak self] matches in
            if matches { self?.showSensitive(on) }
            call.reply(["kind": matches ? "done" : "refused"])
        })
        return true
    }

    private func showSensitive(_ on: Bool) {
        context.contentConfig.sensitiveContentEnabled = on
        content.set(.single(context.contentConfig))
    }

    private func refreshUsage() {
        usage.set(combineLatest(queue: .mainQueue(), context.engine.messages.keepingUnsentFiles(context.engine.resources.collectStorageUsageStats()), accountNetworkUsageStats(account: context.account, reset: [])) |> map { [id = context.peerId] storage, network in
            let wifi = [network.generic.wifi, network.image.wifi, network.video.wifi, network.audio.wifi, network.file.wifi]
            let usage = (storage: StorageUsageSnapshot.totalCount(storage.totalStats), network: wifi.reduce(0) { $0 + $1.incoming + $1.outgoing })
            Self.lastUsage[id] = usage
            return usage
        })
    }

    private func updateDownloads(_ change: @escaping (AutomaticMediaDownloadSettings) -> AutomaticMediaDownloadSettings) {
        _ = updateMediaDownloadSettingsInteractively(engine: context.engine, change).startStandalone()
    }

    private func updateDownloads(_ kind: String, _ change: @escaping (AutomaticMediaDownloadCategoryPeers) -> AutomaticMediaDownloadCategoryPeers) {
        updateDownloads { settings in
            let categories = settings.categories
            switch kind {
            case "video": return settings.with(\.categories, categories.with(\.video, change(categories.video)))
            case "file": return settings.with(\.categories, categories.with(\.files, change(categories.files)))
            default: return settings.with(\.categories, categories.with(\.photo, change(categories.photo)))
            }
        }
    }

    private func updateAutoplay(_ change: @escaping (AutoplayMediaPreferences) -> AutoplayMediaPreferences) {
        _ = updateAutoplayMediaSettingsInteractively(engine: context.engine, change).startStandalone()
    }

    private func updateExceptions(_ ids: [String], _ change: @escaping (inout [AccountSpecificCacheStorageSettings.Value], [EnginePeer.Id]) -> Void) {
        let ids = ids.compactMap { Int64($0).map(EnginePeer.Id.init) }
        _ = context.engine.preferences.update(id: PreferencesKeys.accountSpecificCacheStorageSettings) { entry in
            var settings = entry?.get(AccountSpecificCacheStorageSettings.self) ?? .defaultSettings
            change(&settings.peerStorageTimeoutExceptions, ids)
            return EnginePreferencesEntry(settings)
        }.startStandalone()
    }

    private var state: Signal<LoomAppDataUpdate, NoError> {
        content.set(.single(context.contentConfig) |> then(contentSettingsConfiguration(network: context.account.network)))
        let proxy = context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map { $0.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? .defaultSettings }
        return combineLatest(queue: .mainQueue(), usage.get(), automaticDownloadSettings(engine: context.engine), autoplayMediaSettings(engine: context.engine), proxy, content.get()) |> map { usage, settings, autoplay, proxy, content in
            func category(_ peers: AutomaticMediaDownloadCategoryPeers, size: Bool = true) -> Value {
                ["privateChats": .bool(peers.privateChats), "groups": .bool(peers.groupChats), "channels": .bool(peers.channels), "fileSize": size ? .optionalInt(peers.fileSize) : .null]
            }
            let proxyKind = switch proxy.effectiveActiveServer?.connection { case .socks5: "socks5" case .mtp: "mtp" case .web: "web" case nil: "disabled" }
            return LoomAppDataUpdate([
                "ready": true, "storage": .optionalInt(usage.storage), "network": .optionalInt(usage.network), "autoDownload": .bool(settings.automaticDownload),
                "photo": category(settings.categories.photo, size: false), "video": category(settings.categories.video), "file": category(settings.categories.files),
                "resetEnabled": .bool(settings != settings.withDefaultAutomaticDownload()), "folder": .string(settings.downloadFolder),
                "autoplayGifs": .bool(autoplay.gifs), "autoplayVideos": .bool(autoplay.videos), "proxy": .string(proxyKind),
                "canSensitive": .bool(content.canAdjustSensitiveContent), "sensitive": .bool(content.sensitiveContentEnabled),
            ])
        }
    }

    private func download(_ kind: String) -> Signal<LoomAppDataUpdate, NoError> {
        return combineLatest(automaticDownloadSettings(engine: context.engine), autoplayMediaSettings(engine: context.engine)) |> map { settings, autoplay in
            let categories = settings.categories, peers = switch kind { case "video": categories.video case "file": categories.files default: categories.photo }
            return LoomAppDataUpdate(["ready": true, "privateChats": .bool(peers.privateChats), "groupChats": .bool(peers.groupChats), "channels": .bool(peers.channels),
                                      "fileSize": .optionalInt(peers.fileSize), "preload": .bool(autoplay.preloadVideos)])
        }
    }

    private func exceptions(_ visibility: Signal<LoomTelegramReadVisibility, NoError>) -> Signal<LoomAppDataUpdate, NoError> {
        return combineLatest(storageTimeoutExceptions(context.engine.data), visibility) |> map { [own = context.peerId] peers, visibility in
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
