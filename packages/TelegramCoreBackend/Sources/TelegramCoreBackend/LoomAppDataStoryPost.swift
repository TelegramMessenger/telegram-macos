import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    public func storyPost(mode: String, author: PeerId?, story: EngineStoryItem?, premium: Bool, count: Int,
        peerRecord: @escaping (EnginePeer) -> LoomRecord, compactTitle: @escaping (EnginePeer) -> String,
        kind: @escaping (EnginePeer) -> String, updateAvatars: @escaping ([Peer]) -> Void,
        showBoost: @escaping (PeerId, ChannelBoostStatus, MyBoostStatus?) -> Void, repostMedia: @escaping () -> EngineStoryInputMedia?,
        rewrite: @escaping (Stories.PendingTarget, String, Value, @escaping (String, [MessageTextEntity]) -> Void) -> Void,
        prepare: @escaping (String, Value) -> Signal<[(EngineStoryInputMedia, [MediaArea], String, [MessageTextEntity])]?, NoError>
    ) -> (key: String, close: () -> Void) {
        let key = UUID().uuidString
        storyPosts[key] = StoryPost(engine: engine, hooks: hooks, blocked: BlockedPeersContext(account: engine.account, subject: .stories),
                                    mode: mode, author: author, story: story, premium: premium, count: count,
                                    peerRecord: peerRecord, compactTitle: compactTitle, kind: kind, updateAvatars: updateAvatars,
                                    showBoost: showBoost, repostMedia: repostMedia, rewrite: rewrite, prepare: prepare)
        return (key, { [weak self] in self?.storyPosts.removeValue(forKey: key)?.request.dispose() })
    }

    struct StoryPost {
        let engine: TelegramEngine, hooks: LoomAppDataAccountHooks, blocked: BlockedPeersContext
        let request = MetaDisposable()
        let mode: String, author: PeerId?, story: EngineStoryItem?, premium: Bool, count: Int, peerRecord: (EnginePeer) -> LoomRecord
        let compactTitle: (EnginePeer) -> String, kind: (EnginePeer) -> String, updateAvatars: ([Peer]) -> Void
        let showBoost: (PeerId, ChannelBoostStatus, MyBoostStatus?) -> Void, repostMedia: () -> EngineStoryInputMedia?
        let rewrite: (Stories.PendingTarget, String, Value, @escaping (String, [MessageTextEntity]) -> Void) -> Void
        let prepare: (String, Value) -> Signal<[(EngineStoryInputMedia, [MediaArea], String, [MessageTextEntity])]?, NoError>
        func read(_ requestRead: LoomReadRequest) -> AppValueSignal {
            switch requestRead.fields {
            case .postPreferences:
                let rule: Value
                if mode == "settings", let privacy = story?.privacy {
                    rule = .record(["base": .string(key(privacy.base)), "peers": idList(privacy.additionallyIncludePeers)])
                } else { rule = .null }
                return storyPosterState(engine: engine) |> take(1) |> map { [self] saved in .record(["preferences": saved.map(encodePrivacy) ?? .null, "storyAudience": rule]) }
            case .postingAccount: return watchAccount()
            case .audienceNames(_, let inputAudiences):
                let ids = Set(record(Value.record(inputAudiences)).values.flatMap { peerIds($0) })
                guard !ids.isEmpty else { return .single(.record([:])) }
                return engine.data.subscribe(EngineDataMap(ids.map(EngineItem.Peer.Peer.init))) |> deliverOnMainQueue |> map { [self] peers in
                    .record(peers.reduce(into: [:]) { names, item in if let peer = item.value { names[peerKey(item.key)] = .string(compactTitle(peer)) } })
                }
            case .storyAlbums(_, let inputPeer):
                guard let id = peerId(Value.string(inputPeer)) else { return .single(.record([:])) }
                let list = PeerStoryListContext(account: engine.account, peerId: id, isArchived: false, folderId: nil)
                return list.state |> map { [self, list] state in
                    withExtendedLifetime(list) {
                        .record(["peer": .string(peerKey(id)), "items": .list(state.availableFolders.map {
                            .record(["id": .string(String($0.id)), "title": .string($0.title)])
                        })])
                    }
                }
            default: return .never()
            }
        }
        func perform(_ requestAction: LoomActionRequest, _ call: LoomCall) {
            switch requestAction.fields {
            case .savePostPreferences(_, let inputPrivacy): if mode != "settings" { saveStoryPosterState(engine: engine, privacy: decodePrivacy(Value.record(inputPrivacy))) }
            case .checkStorySender(_, let inputEvent, let inputPeer):
                guard let id = peerId(Value.string(inputPeer)) else { return }
                let availability = engine.messages.checkStoriesUploadAvailability(target: .peer(id))
                run(availability |> map { availability in
                    switch availability {
                    case .available: return [Value.string(inputPeer), "available"]
                    case .channelBoostRequired: return [Value.string(inputPeer), "boost"]
                    default: return [Value.string(inputPeer), "unavailable"]
                    }
                }, call: call, event: inputEvent, fallback: [Value.string(inputPeer), "unavailable"])
            case .postStory(_, let inputEvent, let inputPrivacy, let inputCaption, let inputEntities, let inputPeriod, let inputAlbums):
                let folders = (inputAlbums).compactMap { Int64($0.text) }.sorted()
                let result = submit(privacy: decodePrivacy(Value.record(inputPrivacy)), caption: inputCaption, entities: Value.list(inputEntities), period: Optional(inputPeriod) ?? 24, folders: folders)
                run(result, call: call, event: inputEvent, fallback: ["error"])
            case .cancelStoryPost: request.dispose()
            default: break
            }
        }
        func write(_ requestWrite: LoomWriteRequest, _ call: LoomCall, backend: LoomAppDataAccountBackend) {
            switch requestWrite.fields {
            case .showSenderBoost(_, let inputPeer):
                guard let id = peerId(Value.string(inputPeer)) else { return call.fail("cancelled") }
                backend.complete(call, combineLatest(engine.peers.getChannelBoostStatus(peerId: id), engine.peers.getMyBoostStatus()) |> take(1), value: { [showBoost] stats, status in
                    if let stats { showBoost(id, stats, status) }
                    return .null
                })
            case .blockedAudience:
                let load = blocked.state |> deliverOnMainQueue |> filter { [blocked] state in
                    if !state.isLoadingMore, state.canLoadMore { blocked.loadMore() }
                    return !state.isLoadingMore && !state.canLoadMore
                } |> take(1) |> castError(Void.self) |> mapToSignal { [self] state -> Signal<Value, Void> in
                    guard state.totalCount == state.peers.count else { return .fail(Void()) }
                    return .single(idList(state.peers.map(\.peerId)))
                }
                backend.complete(call, load, value: { $0 })
            case .saveAudience(_, let inputList, let inputIds):
                let ids = peerIds(Value.list(inputIds))
                if inputList == "friends" { backend.complete(call, engine.privacy.updateCloseFriends(peerIds: ids)) }
                else { backend.complete(call, blocked.updatePeerIds(ids)) }
            default: call.fail("unsupported")
            }
        }
        func run(_ signal: Signal<[Value], NoError>, call: LoomCall, event: String, fallback: [Value]) {
            let current = MetaDisposable()
            request.set(current)
            var replied = false
            current.set((signal |> take(1) |> deliverOnMainQueue).start(next: { result in
                replied = true
                call.send(event, result)
            }, completed: { if !replied { call.send(event, fallback) } }))
        }
        private func watchAccount() -> AppValueSignal {
            let ownPeer = engine.data.subscribe(EngineItem.Peer.Peer(id: engine.account.peerId))
            let channels = engine.peers.channelsForStories() |> mapToSignal { [engine = engine] peers in
                engine.data.subscribe(EngineDataMap(peers.map(\.id).map(EngineItem.Peer.ParticipantCount.init)))
                |> map { counts in peers.map { SendAsPeer(peer: $0, subscribers: counts[$0.id]?.flatMap { Int32($0) }, isPremiumRequired: false) } }
            }
            let closeFriends = engine.data.subscribe(EngineItem.Contacts.CloseFriends())
            let limits = engine.data.subscribe(EngineItem.Configuration.UserLimits(isPremium: premium)), visibility = hooks.visibility
            return combineLatest(ownPeer, .single([]) |> then(channels), blocked.state, closeFriends, visibility, limits) |> deliverOnMainQueue |> map { [self] ownPeer, channels, blocked, friends, visibility, limits in
                let own = ownPeer.map { [SendAsPeer(peer: $0, subscribers: nil, isPremiumRequired: false)] } ?? []
                let senders = own + channels.filter { visibility.isVisible($0.peer.id) && $0.peer.id != ownPeer?.id }
                updateAvatars(senders.map { $0.peer._asPeer() })
                let hidden = visibility.hiddenPeerIds.filter { !visibility.allowsActivity(from: $0) }
                return .record(["self": .string(peerKey(self.engine.account.peerId)), "senders": .list(senders.map { sender in
                        var fields = peerRecord(sender.peer)
                        fields["kind"] = .string(kind(sender.peer))
                        fields["subscribers"] = .optionalInt(sender.subscribers)
                        return .record(fields)
                    }), "friends": .list(friends.map { peer in
                        .record(["id": .string(peerKey(peer.id)), "name": visibility.allowsActivity(from: peer.id) ? .string(compactTitle(peer)) : .null])
                    }), "hidden": .record(hidden.reduce(into: [:]) { $0[peerKey($1)] = true }),
                    "blocked": idList(blocked.peers.map(\.peerId)), "captionLimit": .integer(limits.maxStoryCaptionLength)])
            }
        }
        func submit(privacy: StoryPosterResultPrivacy, caption: String, entities: Value, period: Int, folders: [Int64]) -> Signal<[Value], NoError> {
            let engine = self.engine
            let target: Stories.PendingTarget = privacy.sendAsPeerId.map { PeerId($0) }.flatMap { $0 == engine.account.peerId ? nil : .peer($0) } ?? .myStories
            let audience = selectedPrivacy(privacy)
            switch mode {
            case "settings":
                guard let story, author == nil || author == engine.account.peerId else { return .single(["error"]) }
                return outcome(engine.messages.editStoryPrivacy(id: story.id, privacy: audience))
            case "share", "upload":
                guard let media = repostMedia() else { return .single(["error"]) }
                let forward = story.flatMap { story in author.map { Stories.PendingForwardInfo(peerId: $0, storyId: story.id, isModified: false) } }
                return repost(target: target, media: media, privacy: privacy, caption: caption, entities: entities, forwardInfo: forward,
                              music: story?.music?._asMedia() as? TelegramMediaFile)
            default:
                let prepare = self.prepare, count = self.count
                return engine.messages.checkStoriesUploadAvailability(target: target) |> take(1) |> deliverOnMainQueue
                |> mapToSignal { availability -> Signal<[Value], NoError> in
                    switch availability {
                    case let .available(remaining) where remaining >= count:
                        return prepare(caption, entities) |> take(1) |> deliverOnMainQueue |> mapToSignal { media -> Signal<[Value], NoError> in
                            guard let media, media.count == count, !media.isEmpty else { return .single(["preparation"]) }
                            let groupId = Int32.random(in: 2000000 ..< Int32.max)
                            let uploads = media.enumerated().map { index, item in
                                let uploadInfo = media.count > 1 ? StoryUploadInfo(groupingId: groupId, index: Int32(index), total: Int32(media.count)) : nil
                                return engine.messages.uploadStory(target: target, media: item.0, mediaAreas: item.1, text: item.2,
                                                                   entities: item.3, pin: privacy.archive, privacy: audience,
                                                                   isForwardingDisabled: privacy.isForwardingDisabled, period: period * 3600,
                                                                   randomId: Int64.random(in: .min ... .max), forwardInfo: nil, folders: folders, music: nil, uploadInfo: uploadInfo)
                            }
                            return Signal { subscriber in
                                _ = (combineLatest(uploads) |> take(1) |> deliverOnMainQueue).startStandalone(next: { _ in
                                    subscriber.putNext(["ok"])
                                }, completed: { subscriber.putCompletion() })
                                return EmptyDisposable
                            }
                        }
                    case .premiumRequired: return .single(["premium"])
                    case .weeklyLimit: return .single(["weekly"])
                    case .monthlyLimit: return .single(["monthly"])
                    case let .available(remaining) where remaining > 0: return .single(["remaining", .int(Int(remaining))])
                    case .expiringLimit, .available: return .single(["active"])
                    case .channelBoostRequired, .unknownLimit: return .single(["error"])
                    }
                }
            }
        }
        private func repost(target: Stories.PendingTarget, media: EngineStoryInputMedia, privacy: StoryPosterResultPrivacy, caption: String, entities: Value, forwardInfo: Stories.PendingForwardInfo?, music: TelegramMediaFile?) -> Signal<[Value], NoError> {
            let engine = self.engine, rewrite = self.rewrite, audience = selectedPrivacy(privacy)
            return engine.messages.checkStoriesUploadAvailability(target: target) |> take(1) |> deliverOnMainQueue |> map { availability in
                switch availability {
                case .available: rewrite(target, caption, entities) { text, messageEntities in
                        _ = engine.messages.uploadStory(target: target, media: media, mediaAreas: [], text: text, entities: messageEntities,
                                                                 pin: privacy.archive, privacy: audience, isForwardingDisabled: privacy.isForwardingDisabled,
                                                                 period: 24 * 60 * 60, randomId: Int64.random(in: .min ... .max), forwardInfo: forwardInfo, folders: [], music: music).startStandalone()
                    }
                    return ["ok"]
                case .premiumRequired: return ["premium"]
                default: return ["error"]
                }
            }
        }
        private func record(_ value: Value?) -> LoomRecord {
            if case let .record(record)? = value { return record }
            return [:]
        }
        private func peerKey(_ id: PeerId) -> String { String(id.toInt64()) }
        private func peerId(_ value: Value?) -> PeerId? { value.flatMap { Int64($0.text) }.map { PeerId($0) } }
        private func peerIds(_ value: Value?) -> [PeerId] { (value?.asList ?? []).compactMap { peerId($0) } }
        private func idList(_ ids: [PeerId]) -> Value { .list(ids.map { .string(peerKey($0)) }) }
        private func key(_ base: EngineStoryPrivacy.Base) -> String {
            switch base {
            case .everyone: return "everyone"
            case .contacts: return "contacts"
            case .closeFriends: return "friends"
            case .nobody: return "selected"
            }
        }
        private func encodePrivacy(_ privacy: StoryPosterResultPrivacy) -> Value {
            .record(["sendAs": .string(privacy.sendAsPeerId.map(String.init) ?? ""), "selected": .string(key(privacy.selectedPrivacy)), "audiences": .record([
                    "everyone": idList(privacy.privacyEveryone.additionallyIncludePeers), "contacts": idList(privacy.privacyContacts.additionallyIncludePeers),
                    "friends": idList(privacy.privacyFriends.additionallyIncludePeers), "selected": idList(privacy.privacyNobody.additionallyIncludePeers)]),
                "forwardingDisabled": .bool(privacy.isForwardingDisabled), "pin": .bool(privacy.archive)])
        }
        private func decodePrivacy(_ value: Value) -> StoryPosterResultPrivacy {
            let fields = record(value), audiences = record(fields["audiences"])
            let base: EngineStoryPrivacy.Base = switch fields["selected"]?.text {
            case "contacts": .contacts
            case "friends": .closeFriends
            case "selected": .nobody
            default: .everyone
            }
            return .init(sendAsPeerId: peerId(fields["sendAs"])?.toInt64(), privacyEveryone: .init(base: .everyone, additionallyIncludePeers: peerIds(audiences["everyone"])),
                         privacyContacts: .init(base: .contacts, additionallyIncludePeers: peerIds(audiences["contacts"])),
                         privacyFriends: .init(base: .closeFriends, additionallyIncludePeers: peerIds(audiences["friends"])),
                         privacyNobody: .init(base: .nobody, additionallyIncludePeers: peerIds(audiences["selected"])),
                         selectedPrivacy: base, disableForwarding: fields["screenshots"]?.isTruthy != true, archive: fields["pin"]?.isTruthy == true)
        }
        private func selectedPrivacy(_ privacy: StoryPosterResultPrivacy) -> EngineStoryPrivacy {
            switch privacy.selectedPrivacy {
            case .everyone: return privacy.privacyEveryone
            case .contacts: return privacy.privacyContacts
            case .closeFriends: return privacy.privacyFriends
            case .nobody: return privacy.privacyNobody
            }
        }
        private func outcome<E>(_ signal: Signal<Never, E>) -> Signal<[Value], NoError> {
            Signal { subscriber in
                signal.start(error: { _ in
                    subscriber.putNext(["failed"])
                    subscriber.putCompletion()
                }, completed: {
                    subscriber.putNext(["ok"])
                    subscriber.putCompletion()
                })
            }
        }
    }
}

struct StoryPosterResultPrivacy: Codable {
    let sendAsPeerId: Int64?, privacyEveryone: EngineStoryPrivacy, privacyContacts: EngineStoryPrivacy
    let privacyFriends: EngineStoryPrivacy, privacyNobody: EngineStoryPrivacy, selectedPrivacy: EngineStoryPrivacy.Base, disableForwarding: Bool?, archive: Bool
    var isForwardingDisabled: Bool { disableForwarding ?? false }
}

private struct StoryPosterState: Codable { let privacy: Data? }
private var storyPosterKey: EngineDataBuffer {
    let key = EngineDataBuffer(length: 4)
    key.setInt32(0, value: 0)
    return key
}
func storyPosterState(engine: TelegramEngine) -> Signal<StoryPosterResultPrivacy?, NoError> {
    engine.data.get(EngineItem.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.storyPostState, id: storyPosterKey)) |> map { entry in
        guard let data = entry?.get(StoryPosterState.self)?.privacy else { return nil }
        return try? JSONDecoder().decode(StoryPosterResultPrivacy.self, from: data)
    }
}
func saveStoryPosterState(engine: TelegramEngine, privacy: StoryPosterResultPrivacy) {
    let item = StoryPosterState(privacy: try? JSONEncoder().encode(privacy))
    _ = engine.itemCache.put(collectionId: ApplicationSpecificItemCacheCollectionId.storyPostState, id: storyPosterKey, item: item).startStandalone()
}
