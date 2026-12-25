import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import PeerDisplayName
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountHooks {
    public typealias StorageUsageHost = (
        scope: (LoomCall) -> (sessionKey: ObjectIdentifier, peerId: PeerId?, parentKey: ObjectIdentifier?, tag: String?)?,
        appearanceHash: () -> Signal<Int, NoError>,
        savedAvatar: (PeerId) -> String,
        clearWidgetStorage: (PeerId?) -> Void,
        openPeerStorage: (PeerId, ObjectIdentifier) -> Void,
        scrollTop: (LoomCall) -> Void,
        refreshed: (LoomCall, Bool) -> Void,
        configureOuter: (LoomCall) -> Void,
        mediaLayout: (Message, String) -> (spoiler: Bool, sensitive: Bool, hasSpoiler: Bool),
        syncMedia: (LoomCall, String, [(key: String, thumbKey: String, message: Message, name: String, hasArt: Bool)]) -> Void,
        previewMedia: (LoomCall, Message, String) -> Void,
        startAudio: (Message, TelegramMediaFile, String) -> Void,
        showInChat: (Message) -> Void
    )
}

package final class LoomStorageUsageStore {
    var sessions: [ObjectIdentifier: LoomStorageUsageSession] = [:]
    var refs: [ObjectIdentifier: Int] = [:]
    let statsChanges = ValuePipe<Void>()
    package init() {}

    static func stats<T>(changes: ValuePipe<Void>, collect: @escaping () -> Signal<T, NoError>) -> Signal<T, NoError> {
        Signal<Void, NoError>.single(()) |> then(changes.signal()) |> mapToSignal { _ in collect() }
    }

    static func messages(states: Signal<LoomStorageUsageSession.Snapshot, NoError>, load: @escaping (StorageUsageStats) -> Signal<[EngineMessage.Id: EngineMessage], NoError>) -> Signal<[EngineMessage.Id: EngineMessage], NoError> {
        states |> map(\.stats) |> distinctUntilChanged(isEqual: { $0 === $1 }) |> mapToSignal { $0.map(load) ?? .single([:]) }
    }
}

final class LoomStorageUsageSession {
    private static let categoryOrder: [(StorageUsageStats.CategoryKey, String)] = [
        (.photos, "photos"), (.videos, "videos"), (.files, "files"), (.music, "music"),
        (.stickers, "stickers"), (.avatars, "avatars"), (.misc, "misc"), (.stories, "stories"),
    ]
    private static let categoryIds = Dictionary(uniqueKeysWithValues: categoryOrder)
    private static let peerCategories: [(CacheStorageSettings.PeerStorageCategory, String)] = [
        (.privateChats, "privateChats"), (.groups, "groups"), (.channels, "channels"), (.stories, "stories"),
    ]

    struct Snapshot {
        var cacheSettings: CacheStorageSettings = .defaultSettings
        var exceptions: [Peer] = []
        var allStats: AllStorageUsageStats?
        var stats: StorageUsageStats?
        var msgSizes: [EngineMessage.Id: Int64] = [:]
        var appearanceHash: Int = 0
        var totalDeviceBytes: UInt64 = 0
        var peerId: PeerId?
        var cleared = false
        var ignorePeerIds: Set<PeerId> = []
        var ignoreMsgIds: Set<EngineMessage.Id> = []
        var visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false, isVisible: { _ in true })
        var rawMessages: [EngineMessage.Id: EngineMessage] = [:]
        var selectedMessages: Set<EngineMessage.Id> = []
        var selectedPeers: Set<PeerId> = []
        var editing = false

        mutating func clearPeer(_ id: PeerId) {
            ignorePeerIds.insert(id)
            selectedPeers.remove(id)
            selectedMessages = selectedMessages.filter { $0.peerId != id }
            if let stats = allStats?.peers[id]?.stats {
                ignoreMsgIds.formUnion(Self.msgIds(stats))
            }
        }

        mutating func clearMessage(_ id: MessageId) {
            ignoreMsgIds.insert(id)
            selectedMessages.remove(id)
        }

        mutating func clearSelection(removed: [EngineMessage.Id], kept: [EngineMessage.Id]) {
            editing = false
            ignoreMsgIds.formUnion(removed)
            ignorePeerIds.formUnion(selectedPeers.subtracting(kept.map(\.peerId)))
            selectedPeers = []
            selectedMessages = []
        }

        var selectionToClear: (messages: [EngineMessage], excluded: [EngineMessage]) {
            let messages = selectedMessages.compactMap(message)
            let excluded = selectedPeers.flatMap { id in (allStats?.peers[id].map { Self.msgIds($0.stats) } ?? []).compactMap { selectedMessages.contains($0) ? nil : message($0) } }
            return (messages, excluded)
        }

        private func isShown(_ id: EngineMessage.Id) -> Bool { !ignoreMsgIds.contains(id) && visibility.isVisible(id.peerId) }
        private func message(_ id: EngineMessage.Id) -> EngineMessage? { rawMessages[id].flatMap { isShown(id) ? $0 : nil } }
        var messages: [EngineMessage.Id: EngineMessage] { rawMessages.filter { isShown($0.key) } }
        var peer: Peer? { peerId.flatMap { allStats?.peers[$0]?.peer._asPeer() } }
        var peers: [PeerId: AllStorageUsageStats.PeerStats] {
            (allStats?.peers ?? [:]).filter { !ignorePeerIds.contains($0.key) && visibility.isVisible($0.key) }
        }
        static func collection(of media: Media?) -> String? {
            if media is TelegramMediaImage { return "media" }
            guard let file = media as? TelegramMediaFile else { return nil }
            switch MediaResourceUserContentType(file: file) {
            case .file: return "files"
            case .video: return "media"
            case .audio: return "music"
            case .audioVideoMessage: return "voice"
            default: return nil
            }
        }
        func messageList(for tag: String) -> [Message] {
            cleared ? [] : messages.values.map { $0._asMessage() }.filter { Self.collection(of: $0.media.first) == tag }
        }
        var segments: [String] {
            guard !cleared else { return [] }
            var present: Set<String> = []
            for m in messages.values { if let c = Self.collection(of: m.media.first) { present.insert(c) } }
            let peers = (peerId == nil && !self.peers.isEmpty) ? ["peers"] : []
            return peers + ["media", "files", "music", "voice"].filter(present.contains)
        }
        var selectedSize: Int64? {
            guard let allStats else { return nil }
            var size: Int64 = 0, ignore: Set<MessageId> = []
            for id in selectedPeers {
                guard let p = allStats.peers[id] else { continue }
                size += Self.totalCount(p.stats)
                let ids = Self.msgIds(p.stats), sizes = Self.msgSizes(p.stats)
                for msgId in ids where !selectedMessages.contains(msgId) { size -= sizes[msgId] ?? 0 }
                ignore.formUnion(ids)
            }
            for id in selectedMessages where !ignore.contains(id) { size += msgSizes[id] ?? 0 }
            return size
        }
        static func totalCount(_ stats: StorageUsageStats) -> Int64 { stats.categories.values.reduce(0) { $0 + $1.size } }
        static func msgIds(_ stats: StorageUsageStats) -> Set<EngineMessage.Id> {
            var ids: Set<EngineMessage.Id> = []
            for v in stats.categories.values { ids.formUnion(v.messages.keys) }
            return ids
        }
        static func msgSizes(_ stats: StorageUsageStats) -> [EngineMessage.Id: Int64] {
            var out: [EngineMessage.Id: Int64] = [:]
            for v in stats.categories.values { for (k, s) in v.messages { out[k] = s } }
            return out
        }
    }

    let key: ObjectIdentifier
    private let engine: TelegramEngine, hooks: LoomAppDataAccountHooks, host: LoomAppDataAccountHooks.StorageUsageHost
    private let stateValue: Atomic<Snapshot>, statePromise = Promise<Snapshot>(), statsPromise = Promise<AllStorageUsageStats?>()
    private let disposables = DisposableSet()
    private weak var parentSession: LoomStorageUsageSession?
    private let statsChanges: ValuePipe<Void>
    private var outerCall: LoomCall?, indexedMessages: [String: [String: Message]] = [:]

    init(key: ObjectIdentifier, engine: TelegramEngine, hooks: LoomAppDataAccountHooks, host: LoomAppDataAccountHooks.StorageUsageHost, peerId: PeerId?, parent: LoomStorageUsageSession?, statsChanges: ValuePipe<Void>) {
        (self.key, self.engine, self.hooks, self.host, self.parentSession, self.statsChanges) = (key, engine, hooks, host, parent, statsChanges)
        var initial = Snapshot()
        initial.peerId = peerId
        self.stateValue = Atomic(value: initial)
        self.statePromise.set(.single(initial))
        statsPromise.set(LoomStorageUsageStore.stats(changes: statsChanges) { engine.resources.collectStorageUsageStats() |> map(Optional.init) })
        let cacheSettings: Signal<CacheStorageSettings, NoError> = hooks.accountManager.map { manager in
            manager.sharedData(keys: [SharedDataKeys.cacheStorageSettings]) |> map {
                $0.entries[SharedDataKeys.cacheStorageSettings]?.get(CacheStorageSettings.self) ?? .defaultSettings
            }
        } ?? .single(.defaultSettings)
        let postbox = engine.account.postbox, exKey: PostboxViewKey = .preferences(keys: Set([PreferencesKeys.accountSpecificCacheStorageSettings]))
        let exceptions = postbox.combinedView(keys: [exKey]) |> map { views -> AccountSpecificCacheStorageSettings in
            (views.views[exKey] as? PreferencesView)?.values[PreferencesKeys.accountSpecificCacheStorageSettings]?.get(AccountSpecificCacheStorageSettings.self) ?? .defaultSettings
        } |> mapToSignal { settings in
            postbox.transaction { tx in settings.peerStorageTimeoutExceptions.compactMap { tx.getPeer($0.key) } }
        }
        let capacity = (try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())[.systemSize] as? UInt64) ?? 0
        let combined = combineLatest(cacheSettings, exceptions, statsPromise.get(), host.appearanceHash(), hooks.visibility)
        disposables.add(combined.start(next: { [weak self] cache, ex, allStats, appearanceHash, visibility in
            self?.update { s in
                s.visibility = visibility; s.cacheSettings = cache
                s.exceptions = ex.filter { visibility.isVisible($0.id) }
                s.allStats = allStats; s.appearanceHash = appearanceHash; s.totalDeviceBytes = capacity
                if let allStats {
                    s.selectedPeers.formIntersection(allStats.peers.keys)
                    s.stats = s.peerId.map { s.peers[$0]?.stats } ?? allStats.totalStats
                    s.msgSizes = s.stats.map(Snapshot.msgSizes) ?? [:]
                }
            }
        }))
        disposables.add(LoomStorageUsageStore.messages(states: statePromise.get()) { [engine, stateValue] stats in
            engine.resources.renderStorageUsageStatsMessages(stats: stats, categories: stats.categories.map(\.key), existingMessages: stateValue.with { $0 }.messages)
        }.start(next: { [weak self] messages in self?.update { $0.rawMessages = messages } }))
    }
    deinit { disposables.dispose() }

    private func update(_ body: (inout Snapshot) -> Void) {
        let next = stateValue.modify { var copy = $0; body(&copy); return copy }
        statePromise.set(.single(next))
    }

    private func refresh() {
        DispatchQueue.main.async { [weak self, statsChanges] in
            statsChanges.putNext(())
            guard let self else { return }
            let (peerId, cleared) = self.stateValue.with { ($0.peerId, $0.cleared) }
            if let parent = self.parentSession, let peerId, cleared {
                parent.update { $0.clearPeer(peerId) }
            }
            if let call = self.outerCall { self.host.refreshed(call, cleared) }
        }
    }

    private static func messageKey(_ id: MessageId) -> String { "\(id.peerId.toInt64())_\(id.namespace)_\(id.id)" }

    func observeScreen(_ call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        outerCall = call
        host.configureOuter(call)
        let avatarName = hooks.avatarName
        let sig = statePromise.get() |> map { s -> (Value, [Peer]) in
            let stats = s.stats, peer = s.peer
            let categories: [Value] = Self.categoryOrder.compactMap { key, id in
                stats?.categories[key].map { ["id": .string(id), "bytes": .int(Int($0.size))] }
            }
            let keep = Dictionary(uniqueKeysWithValues: Self.peerCategories.map { ($0.1, Value.int(Int(s.cacheSettings.categoryStorageTimeout[$0.0] ?? .max))) })
            let exceptions: [Value] = s.exceptions.map { p in
                let isUser = p is TelegramUser
                let isGroup = p is TelegramGroup || ((p as? TelegramChannel).map { if case .group = $0.info { true } else { $0.flags.contains(.isGigagroup) } } ?? false)
                let isChannel = (p as? TelegramChannel).map { if case .broadcast = $0.info { true } else { false } } ?? false
                return ["user": .bool(isUser), "group": .bool(isGroup), "channel": .bool(isChannel)]
            }
            let value: Value = [
                "ready": .bool(s.allStats != nil), "headerAppearance": .int(s.appearanceHash),
                "peer": .string(s.peerId.map { String($0.toInt64()) } ?? ""), "avatar": .string(peer.map { avatarName($0.id) } ?? ""),
                "title": .string(peer.map { PeerDisplayRule.named($0) } ?? ""), "cleared": .bool(s.cleared), "hasStats": .bool(stats != nil),
                "total": .int(Int(stats.map(Snapshot.totalCount) ?? 0)), "allTotal": .int(Int(s.allStats.map { Snapshot.totalCount($0.totalStats) } ?? 0)),
                "device": .int(Int(clamping: s.totalDeviceBytes)), "categories": .list(categories),
                "limit": .int(Int(s.cacheSettings.defaultCacheStorageLimitGigabytes)), "keep": .record(keep), "exceptions": .list(exceptions),
                "segments": .bool(!s.segments.isEmpty), "tabs": .list(s.segments.map(Value.string)),
                "editing": .bool(s.editing), "selecting": .bool(s.editing && (!s.selectedPeers.isEmpty || !s.selectedMessages.isEmpty)),
                "selectedBytes": .int(s.selectedSize.map(Int.init) ?? -1), "hasMessages": .bool(!s.messages.isEmpty), "hasPeers": .bool(!s.peers.isEmpty),
            ]
            return (value, peer.map { [$0] } ?? [])
        } |> distinctUntilChanged(isEqual: { $0.0 == $1.0 }) |> deliverOnMainQueue
        return sig.start(next: { emit(LoomAppDataUpdate($0.0, native: $0.1)) }).dispose
    }

    func observeChats(_ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let accountPeerId = engine.account.peerId, savedAvatar = host.savedAvatar
        let sig: Signal<(Value, [Peer]), NoError> = statePromise.get() |> map { s -> (Value, [Peer]) in
            var peers: [Peer] = []
            let records: [Value] = s.peers.values.map { row in
                let peer = row.peer._asPeer(); peers.append(peer)
                return .record(["id": .peerKey(peer.id), "namespace": .int(Int(peer.id.namespace._internalGetInt32Value())),
                                "peerId": .int(Int(peer.id.id._internalGetInt64Value())), "title": .string(PeerDisplayRule.named(peer)),
                                "isSelf": .bool(peer.id == accountPeerId), "avatar": .string(savedAvatar(peer.id)),
                                "bytes": .int(Int(Snapshot.totalCount(row.stats))), "selected": .bool(s.selectedPeers.contains(peer.id))])
            }
            return (.record(["ready": true, "editing": .bool(s.editing), "peers": .list(records)]), peers)
        } |> distinctUntilChanged(isEqual: { $0.0 == $1.0 }) |> deliverOnMainQueue
        return sig.start(next: { emit(LoomAppDataUpdate($0.0, native: $0.1)) }).dispose
    }

    func observeMedia(tag: String, call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let host = self.host
        typealias SyncItem = (key: String, thumbKey: String, message: Message, name: String, hasArt: Bool)
        let sig: Signal<(Value, [SyncItem]), NoError> = statePromise.get() |> map { s -> (Value, [SyncItem]) in
            let sized: [(Message, Int64)] = s.messageList(for: tag).compactMap { m in s.msgSizes[m.id].map { (m, $0) } }
            let list = sized.sorted { a, b in
                if a.1 != b.1 { return a.1 > b.1 }
                return a.0.id > b.0.id
            }
            var sync: [SyncItem] = []
            let records: [Value] = list.map { message, size in
                let file = message.media.first as? TelegramMediaFile
                let isInstantVideo = file?.isInstantVideo == true, isVideo = file?.isVideo == true
                let isVoice = file?.isVoice == true, isMusic = file?.isMusic == true
                let isAnimated = file?.isAnimated == true
                let audio = tag != "media" && (isInstantVideo || isMusic || isVoice)
                let layout: (spoiler: Bool, sensitive: Bool, hasSpoiler: Bool) = tag == "media" ? host.mediaLayout(message, tag) : (false, false, false)
                let (kind, name): (String, String?) = if tag == "media" { (isAnimated ? "gif" : isVideo ? "video" : "photo", nil) }
                    else if message.media.first is TelegramMediaImage { ("photo", nil) }
                    else if let file, isMusic { ("music", Self.musicTitle(file)) }
                    else if isVoice { ("voice", nil) }
                    else if isInstantVideo { ("videoMessage", nil) }
                    else if isVideo { ("video", nil) }
                    else { ("file", file?.fileName) }
                let key = Self.messageKey(message.id)
                let thumbKey = layout.spoiler ? key + ":spoiler" : key
                let hasArt = !(audio || (layout.spoiler && !layout.hasSpoiler))
                sync.append((key, thumbKey, message, name ?? "", hasArt))
                let fields: LoomRecord = [
                    "id": .string(key), "kind": .string(kind), "name": name.map(Value.string) ?? .null, "timestamp": .int(Int(message.timestamp)),
                    "bytes": .int(Int(size)), "art": .string(hasArt ? "media:" + thumbKey : ""), "audio": .bool(audio), "instantVideo": .bool(isInstantVideo),
                    "playable": .bool(isVideo || isInstantVideo), "spoiler": .bool(layout.spoiler),
                    "sensitive": .bool(layout.spoiler && layout.sensitive), "picked": .bool(s.selectedMessages.contains(message.id)),
                ]
                return .record(fields)
            }
            return (.record(["ready": true, "editing": .bool(s.editing), "items": .list(records)]), sync)
        } |> deliverOnMainQueue
        return sig.start(next: { [weak self] value, sync in
            guard let self else { return }
            self.indexedMessages[tag] = Dictionary(uniqueKeysWithValues: sync.map { ($0.key, $0.message) })
            host.syncMedia(call, tag, sync)
            emit(LoomAppDataUpdate(value))
        }).dispose
    }

    private static func musicTitle(_ file: TelegramMediaFile) -> String {
        for attr in file.attributes {
            if case let .Audio(_, _, title, _, _) = attr, let title, !title.isEmpty { return title }
        }
        return file.fileName ?? ""
    }

    func perform(_ requestAction: LoomActionRequest, tag: String?, _ call: LoomCall) {
        switch requestAction.fields {
        case .storageUsageSetEditing(let editing):
            update { s in
                guard s.editing != editing else { return }
                s.editing = editing
                if !editing { s.selectedMessages = []; s.selectedPeers = [] }
            }
        case .storageUsageClearAll(let inputIds, let inputAll):
            let idSet = Set((inputIds).map(\.text)), all = inputAll, current = stateValue.with { $0 }
            let categories = (current.stats?.categories ?? [:]).keys.filter { Self.categoryIds[$0].map(idSet.contains) ?? false }
            _ = engine.resources.clearStorage(peerId: current.peerId, categories: Array(categories), includeMessages: [], excludeMessages: []).start(completed: refresh)
            if all { host.clearWidgetStorage(current.peerId) }
            update { s in s.cleared = all; s.editing = false; s.selectedPeers = []; s.selectedMessages = [] }
        case .storageUsageClearSelected:
            let current = stateValue.with { $0 }, (messages, excluded) = current.selectionToClear
            _ = engine.resources.clearStorage(peerIds: current.selectedPeers, includeMessages: messages, excludeMessages: excluded).start(completed: refresh)
            update { $0.clearSelection(removed: messages.map(\.id), kept: excluded.map(\.id)) }
        case .storageUsageScrollTop: host.scrollTop(call)
        case .storageUsageChatToggle(let inputId):
            guard let id = LoomAppDataRecords.peerId(inputId) else { return }
            update { s in
                guard !s.ignorePeerIds.contains(id), let stats = s.allStats?.peers[id]?.stats else { return }
                let ids = Snapshot.msgIds(stats)
                if s.selectedPeers.contains(id) { s.selectedPeers.remove(id); s.selectedMessages.subtract(ids) }
                else { s.selectedPeers.insert(id); s.selectedMessages.formUnion(ids) }
                s.editing = true
            }
        case .storageUsageChatOpen(let inputId):
            guard let id = LoomAppDataRecords.peerId(inputId) else { return }
            host.openPeerStorage(id, key)
        case .storageUsageChatClear(let inputId):
            guard let id = LoomAppDataRecords.peerId(inputId) else { return }
            _ = engine.resources.clearStorage(peerIds: [id], includeMessages: [], excludeMessages: []).start(completed: refresh)
            update { $0.clearPeer(id) }
        case .storageMediaSelect(let key, _, _), .storageMediaPreview(let key), .storageMediaStartAudio(let key), .storageMediaShowInChat(let key), .storageMediaClear(let key):
            guard let tag, let message = indexedMessages[tag]?[key] else { return }
            let eligible: (Snapshot) -> Bool = { s in
                !s.cleared && !s.ignoreMsgIds.contains(message.id) && s.visibility.isVisible(message.id.peerId) && s.rawMessages[message.id] != nil && s.msgSizes[message.id] != nil
            }
            if case .storageMediaSelect(_, let op, let paint) = requestAction.fields {
                let (enter, selected): (Bool, Bool?) = switch op {
                case "select": (true, true) case "toggle": (false, nil) case "paint" where tag == "media" && paint != nil: (false, paint)
                default: (false, nil)
                }
                guard op == "select" || op == "toggle" || (op == "paint" && tag == "media" && paint != nil) else { return }
                update { s in
                    guard (s.editing || enter), eligible(s) else { return }
                    s.editing = true
                    if selected ?? !s.selectedMessages.contains(message.id) { s.selectedMessages.insert(message.id) } else { s.selectedMessages.remove(message.id) }
                }
                return
            }
            let current = stateValue.with { $0 }
            guard eligible(current) else { return }
            switch requestAction.operation {
            case .storageMediaPreview: host.previewMedia(call, message, tag)
            case .storageMediaStartAudio:
                if (tag == "music" || tag == "voice"), let file = message.media.first as? TelegramMediaFile { host.startAudio(message, file, tag) }
            case .storageMediaShowInChat: host.showInChat(message)
            case .storageMediaClear:
                let bytes = current.allStats?.peers[message.id.peerId].flatMap { Snapshot.msgSizes($0.stats)[message.id] } ?? 0
                update { $0.clearMessage(message.id) }
                _ = engine.resources.clearStorage(messages: [EngineMessage(message)]).start(completed: refresh)
                call.send("cleared", [.int(Int(bytes))])
            default: break
            }
        default: break
        }
    }
}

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
    package func startStorageUsage(_ read: LoomAppDataRead, _ call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        guard let host = hooks.storageUsageHost(), let scope = host.scope(call) else { emit(.emptyUpdate); return {} }
        let store = storageUsageStore
        let session: LoomStorageUsageSession
        if let existing = store.sessions[scope.sessionKey] {
            session = existing
        } else {
            let parent = scope.parentKey.flatMap { store.sessions[$0] }
            session = LoomStorageUsageSession(key: scope.sessionKey, engine: engine, hooks: hooks, host: host, peerId: scope.peerId, parent: parent, statsChanges: store.statsChanges)
            store.sessions[scope.sessionKey] = session
        }
        store.refs[scope.sessionKey, default: 0] += 1
        let stop: () -> Void
        switch read {
        case .storageUsageScreen: stop = session.observeScreen(call, emit)
        case .storageUsageChats: stop = session.observeChats(emit)
        case .storageUsageMedia: stop = session.observeMedia(tag: scope.tag ?? "files", call: call, emit)
        default: stop = {}
        }
        return {
            stop()
            let left = (store.refs[scope.sessionKey] ?? 1) - 1
            if left <= 0 { store.refs[scope.sessionKey] = nil; store.sessions[scope.sessionKey] = nil }
            else { store.refs[scope.sessionKey] = left }
        }
    }

    package func performStorageUsageAction(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard let host = hooks.storageUsageHost(), let scope = host.scope(call),
              let session = storageUsageStore.sessions[scope.sessionKey] else { return }
        session.perform(requestAction, tag: scope.tag, call)
    }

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
