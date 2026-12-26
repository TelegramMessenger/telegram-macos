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

    struct SharedMediaSource {
        let sensitivity: AppValueSignal, state: AppValueSignal, page: (String) -> Void, fetch: ((String) -> Void)?, cancel: ((String, Bool) -> Void)?
        let save: ((String, Int?, @escaping (String) -> Void) -> Void)?
    }
    public func sharedMedia(settings: Signal<ContentSettingsConfiguration, NoError>, state: AppValueSignal, page: @escaping (String) -> Void,
        fetch: ((String) -> Void)?, cancel: ((String, Bool) -> Void)?, save: ((String, Int?, @escaping (String) -> Void) -> Void)?
    ) -> (key: String, close: () -> Void, settings: Signal<AutomaticMediaDownloadSettings, NoError>,
        observe: (MessageId, MediaResourceId, Bool, Signal<MediaResourceStatus, NoError>) -> Signal<(MediaResourceStatus, Bool, String), NoError>,
        discard: (MessageId) -> Void) {
        let sensitivity = settings |> map { settings -> Value in ["enabled": .bool(settings.sensitiveContentEnabled), "canAdjust": .bool(settings.canAdjustSensitiveContent)] }
        let (key, close) = register(\.sharedMediaSources, SharedMediaSource(sensitivity: sensitivity, state: state, page: page, fetch: fetch, cancel: cancel, save: save))
        return (key, close, engine.mediaDownloadSettings(), engine.observeSharedMedia, engine.discardUnsentMedia)
    }
}

extension TelegramEngine {
    func observeSharedMedia(_ id: MessageId, _ resource: MediaResourceId, _ pending: Bool, _ initial: Signal<MediaResourceStatus, NoError>) -> Signal<(MediaResourceStatus, Bool, String), NoError> {
        var status = initial
        if pending {
            status = combineLatest(status, account.pendingMessageManager.pendingMessageStatus(id)) |> map { status, pending in
                pending.0.map { .Fetching(isActive: true, progress: $0.progress.progress) } ?? status
            }
        }
        return combineLatest(status, resources.data(id: .init(resource))) |> map { ($0, $1.isComplete, $1.storagePath) }
    }
    func mediaDownloadSettings() -> Signal<AutomaticMediaDownloadSettings, NoError> { automaticDownloadSettings(postbox: account.postbox) }
    func discardUnsentMedia(_ id: MessageId) {
        let messages = self.messages
        _ = account.postbox.transaction { messages.deleteMessages(transaction: $0, ids: [id]) }.start()
    }
    func enableSensitiveMedia() { _ = updateRemoteContentSettingsConfiguration(postbox: account.postbox, network: account.network, sensitiveContentEnabled: true).start() }
}

extension LoomAppDataAccountBackend {
    public typealias ProfileMediaSources = (
        stories: StoryListContext, archive: StoryListContext?, peer: Signal<PeerView, NoError>, tracked: Signal<PeerView, NoError>,
        messages: ([MessageId]) -> Signal<[Message], NoError>, history: (ChatLocationInput, HistoryViewInputTag?) -> Signal<(Bool, Bool), NoError>,
        hasSaved: Signal<Bool, NoError>, mainTab: Signal<TelegramProfileTab?, NoError>,
        commonGroups: Signal<Int32, NoError>, channels: Signal<(Bool, Int32), NoError>, bots: Signal<Int32, NoError>,
        savedMessages: Signal<Int32, NoError>, saved: Signal<Int32, NoError>, gifts: Signal<Int32, NoError>,
        summaries: (PeerId, Int64?, [MessageTags]) -> Signal<[MessageTags: Int32], NoError>, connect: (AppValueSignal, @escaping () -> Void) -> (String, () -> Void))
    public func profileMediaSources(peer: PeerId, bot: Bool, archive: Bool) -> ProfileMediaSources {
        let engine = self.engine, account = engine.account, stories: StoryListContext = bot
            ? BotPreviewStoryListContext(account: account, engine: engine, peerId: peer, language: nil, assumeEmpty: false)
            : PeerStoryListContext(account: account, peerId: peer, isArchived: false, folderId: nil)
        let archived = archive ? PeerStoryListContext(account: account, peerId: peer, isArchived: true, folderId: nil) : nil
        let history: (ChatLocationInput, HistoryViewInputTag?) -> Signal<(Bool, Bool), NoError> = { location, tag in
            account.viewTracker.aroundMessageOfInterestHistoryViewForLocation(location, count: 3, tag: tag) |> map { view, _, _ in (!view.entries.isEmpty, view.isLoading) }
        }
        let summaries: (PeerId, Int64?, [MessageTags]) -> Signal<[MessageTags: Int32], NoError> = { id, thread, tags in
            if thread == nil, tags.contains(.polls), id.namespace == Namespaces.Peer.CloudChannel || id.namespace == Namespaces.Peer.CloudGroup {
                return combineLatest(tags.map { tag -> Signal<Int32, NoError> in
                    let local = engine.data.subscribe(EngineItem.Messages.MessageCount(peerId: id, threadId: nil, tag: tag)) |> map { Int32(clamping: $0 ?? 0) } |> distinctUntilChanged
                    guard [MessageTags.polls, .file, .music, .webPage].contains(tag) else { return local }
                    return local |> mapToSignal { cached -> Signal<Int32, NoError> in
                        let location = SearchMessagesLocation.peer(peerId: id, fromId: nil, tags: tag, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
                        return Signal<Int32, NoError>.single(cached) |> then(engine.messages.searchMessages(location: location, query: "", state: nil, limit: 1) |> map { result, _ in result.totalCount > 0 ? result.totalCount : cached })
                    }
                }) |> map { Dictionary(uniqueKeysWithValues: zip(tags, $0)) } |> distinctUntilChanged
            }
            return engine.data.subscribe(EngineDataMap(tags.map {
                EngineItem.Messages.MessageCount(peerId: id, threadId: thread, tag: $0)
            })) |> map { values in Dictionary(uniqueKeysWithValues: values.map { ($0.key.tag, $0.value.flatMap(Int32.init) ?? 0) }) }
        }
        let channels = engine.peers.recommendedChannels(peerId: peer) |> map { ($0?.channels.isEmpty == false, $0?.count ?? 0) }
        let bots = engine.peers.recommendedBots(peerId: peer) |> map { Int32($0?.bots.count ?? 0) }
        let groups = engine.data.subscribe(EngineItem.Peer.CommonGroupCount(id: peer)) |> map { Int32($0 ?? 0) }
        let saved = engine.data.subscribe(EngineItem.Messages.MessageCount(peerId: account.peerId, threadId: peer.toInt64(), tag: [])) |> map { Int32($0 ?? 0) }
        let gifts = engine.data.subscribe(EngineItem.Peer.StarGiftsCount(id: peer)) |> map { $0 ?? 0 }
        let main = engine.data.subscribe(EngineItem.Peer.ProfileMainTab(id: peer))
        let savedMessages = engine.messages.savedMessagesPeersStats() |> map { Int32($0 ?? 0) }
        return (stories, archived, engine.loomProfileView(peerId: peer), engine.loomReadPeerView(peer), engine.profileMessages, history,
                engine.hasSavedMessages(), main, groups, channels, bots, savedMessages, saved, gifts, summaries, { [weak self] state, start in
                    let key = UUID().uuidString
                    self?.profileMedia[key] = (peer, state, start)
                    return (key, { [weak self] in self?.profileMedia.removeValue(forKey: key) })
                })
    }
}

private extension TelegramEngine {
    func profileMessages(_ ids: [MessageId]) -> Signal<[Message], NoError> { account.postbox.messagesAtIds(ids) }
    func hasSavedMessages() -> Signal<Bool, NoError> {
        let key: PostboxViewKey = .savedMessagesIndex(peerId: account.peerId)
        return account.postbox.combinedView(keys: [key]) |> map { ($0.views[key] as? MessageHistorySavedMessagesIndexView)?.items.isEmpty == false }
    }
}
