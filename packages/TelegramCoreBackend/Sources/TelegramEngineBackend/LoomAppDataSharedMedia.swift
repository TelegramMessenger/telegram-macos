import Foundation
import InAppSettings
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    final class TransferSource {
        private let resource: (String) -> MediaResource?
        private let play: ((String) -> Void)?
        private let fetch: ((String, Bool) -> Void)?
        private var observation: UUID?
        private var current: [String: (MediaResourceId, EngineMediaResource.FetchStatus, Double?)] = [:]

        init(resource: @escaping (String) -> MediaResource?, play: ((String) -> Void)?, fetch: ((String, Bool) -> Void)?) {
            (self.resource, self.play, self.fetch) = (resource, play, fetch)
        }

        func observe(_ engine: TelegramEngine, _ keys: [String], _ emit: @escaping (Value) -> Void) -> () -> Void {
            let token = UUID()
            observation = token
            current.removeAll()
            let streams = keys.compactMap { key -> Signal<(String, MediaResourceId, EngineMediaResource.FetchStatus), NoError>? in
                guard let item = resource(key) else { return nil }
                if play == nil, item is LocalFileReferenceMediaResource { return .single((key, item.id, .Local)) }
                return engine.resources.status(resource: EngineMediaResource(item), approximateSynchronousValue: play != nil)
                    |> map { (key, item.id, $0) }
            }
            guard !streams.isEmpty else { emit(.record([:])); return {} }
            let subscription = (combineLatest(streams) |> deliverOnMainQueue).start(next: { [weak self] entries in
                guard let self, self.observation == token else { return }
                var results: [String: Value] = [:]
                for (key, id, state) in entries {
                    let changed = self.current[key].flatMap { $0.1 == state ? $0.2 : ProcessInfo.processInfo.systemUptime }
                    self.current[key] = (id, state, changed)
                    let kind: String, progress: Float
                    switch state {
                    case .Local: (kind, progress) = ("local", 1)
                    case let .Remote(value): (kind, progress) = ("remote", value)
                    case let .Fetching(_, value): (kind, progress) = ("fetching", value)
                    case let .Paused(value): (kind, progress) = ("paused", value)
                    }
                    results[key] = ["kind": .string(kind), "progress": .double(Double(progress)), "changedAt": changed.map(Value.double) ?? .null]
                }
                emit(.record(results))
            })
            return { [weak self] in
                subscription.dispose()
                guard self?.observation == token else { return }
                self?.observation = nil
                self?.current.removeAll()
            }
        }

        func activate(_ key: String, play requested: Bool, cancel: Bool = false) {
            guard let (id, state, _) = current[key], resource(key)?.id == id else { return }
            switch state {
            case .Local where requested, .Remote where requested: play?(key)
            case .Local: break
            case .Remote: if !cancel { fetch?(key, false) }
            case .Fetching, .Paused: if !requested && cancel { fetch?(key, true) }
            }
        }
    }

    public func bindTransfers(resource: @escaping (String) -> MediaResource?, play: ((String) -> Void)? = nil,
                              fetch: ((String, Bool) -> Void)? = nil) -> (key: String, close: () -> Void) {
        register(\.transfers, TransferSource(resource: resource, play: play, fetch: fetch))
    }
}

public extension TelegramEngine.Messages {
    func loadChatMessage(_ id: MessageId) -> Signal<Message?, GetMessagesError> {
        getMessagesLoadIfNecessary([id]) |> mapToSignal { result -> Signal<Message?, GetMessagesError> in
            guard case let .result(messages) = result else { return .complete() }
            return .single(messages.first)
        } |> take(1)
    }
}

public extension TelegramEngine {
    func observeSharedMedia(_ id: MessageId, _ resource: MediaResourceId, _ pending: Bool, _ initial: Signal<MediaResourceStatus, NoError>) -> Signal<(MediaResourceStatus, Bool, String), NoError> {
        var status = initial
        if pending {
            status = combineLatest(status, account.pendingMessageManager.pendingMessageStatus(id)) |> map { status, pending in
                pending.0.map { .Fetching(isActive: true, progress: $0.progress.progress) } ?? status
            }
        }
        return combineLatest(status, resources.data(id: .init(resource))) |> map { ($0, $1.isComplete, $1.storagePath) }
    }
    func mediaDownloadSettings() -> Signal<AutomaticMediaDownloadSettings, NoError> { automaticDownloadSettings(engine: self) }
    package func stickerPreferences() -> Signal<StickerSettings, NoError> { stickerSettings(postbox: account.postbox) }
    package func updateStickerPreferences(_ change: @escaping (StickerSettings) -> StickerSettings) -> Signal<Void, NoError> {
        updateStickerSettingsInteractively(postbox: account.postbox, change)
    }
    func discardUnsentMedia(_ id: MessageId) {
        _ = account.postbox.transaction { [messages] in messages.deleteMessages(transaction: $0, ids: [id]) }.start()
    }
    func enableSensitiveMedia() { _ = updateRemoteContentSettingsConfiguration(postbox: account.postbox, network: account.network, sensitiveContentEnabled: true).start() }
    func profileMessages(_ ids: [MessageId]) -> Signal<[Message], NoError> { account.postbox.messagesAtIds(ids) }
    func hasSavedMessages() -> Signal<Bool, NoError> {
        storedView(.savedMessagesIndex(peerId: account.peerId), \MessageHistorySavedMessagesIndexView.items, default: []) |> map { !$0.isEmpty }
    }
    func hasMediaHistory(location: ChatLocationInput, tag: HistoryViewInputTag?) -> Signal<(Bool, Bool), NoError> {
        account.viewTracker.aroundMessageOfInterestHistoryViewForLocation(location, count: 3, tag: tag) |> map { view, _, _ in (!view.entries.isEmpty, view.isLoading) }
    }
    func peerMediaSummaries(peerId id: PeerId, threadId thread: Int64?, tags: [MessageTags]) -> Signal<[MessageTags: Int32], NoError> {
        if thread == nil, tags.contains(.polls), id.namespace == Namespaces.Peer.CloudChannel || id.namespace == Namespaces.Peer.CloudGroup {
            return combineLatest(tags.map { tag -> Signal<Int32, NoError> in
                let local = data.subscribe(EngineItem.Messages.MessageCount(peerId: id, threadId: nil, tag: tag)) |> map { Int32(clamping: $0 ?? 0) } |> distinctUntilChanged
                guard [MessageTags.polls, .file, .music, .webPage].contains(tag) else { return local }
                return local |> mapToSignal { cached -> Signal<Int32, NoError> in
                    let location = SearchMessagesLocation.peer(peerId: id, fromId: nil, tags: tag, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
                    return Signal<Int32, NoError>.single(cached) |> then(self.messages.searchMessages(location: location, query: "", state: nil, limit: 1) |> map { result, _ in result.totalCount > 0 ? result.totalCount : cached })
                }
            }) |> map { Dictionary(uniqueKeysWithValues: zip(tags, $0)) } |> distinctUntilChanged
        }
        return data.subscribe(EngineDataMap(tags.map {
            EngineItem.Messages.MessageCount(peerId: id, threadId: thread, tag: $0)
        })) |> map { values in Dictionary(uniqueKeysWithValues: values.map { ($0.key.tag, $0.value.flatMap(Int32.init) ?? 0) }) }
    }
    func peerStoryStats(peerIds: Set<PeerId>) -> Signal<[PeerId: PeerStoryStats], NoError> {
        storedView(.peerStoryStats(peerIds: peerIds), \PeerStoryStatsView.storyStats, default: [:])
    }
    func peerInputActivitiesMap(peerId: PeerId) -> Signal<[PeerId: PeerInputActivity], NoError> {
        account.peerInputActivities(peerId: .init(peerId: peerId, category: .global))
            |> map { Dictionary($0.map { ($0.0, $0.1) }, uniquingKeysWith: { _, latest in latest }) }
    }
    func refreshStoryStats(peerIds: [PeerId]) {
        account.viewTracker.refreshStoryStatsForPeerIds(peerIds: peerIds)
    }
}
