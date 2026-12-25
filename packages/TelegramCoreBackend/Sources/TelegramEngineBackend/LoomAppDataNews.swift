import Foundation
import InAppSettings
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    func newsSettingsRead(_ requestRead: LoomReadRequest) -> AppDataSignal? {
        switch requestRead.fields {
        case .newsSettings:
            return engine.feed.settings() |> map { value in
                let s = value ?? .default
                return LoomAppDataUpdate(LoomAppData.newsSettings(excludeArchive: s.excludeArchive, filterIds: s.filterIds, openAdded: s.openAdded, forYouTranslateToLanguage: s.forYouTranslateToLanguage, forYouDoNotTranslateLanguages: s.forYouDoNotTranslateLanguages))
            }
        case .newsInterests:
            return engine.feed.interestCategories() |> map { value in
                guard let c = value else { return LoomAppDataUpdate(.null) }
                let cats = c.categories.map { LoomAppData.newsInterest(id: $0.id, title: $0.title, emoji: $0.emoji, emojiFileId: $0.emojiFileId) }
                return LoomAppDataUpdate(LoomAppData.newsInterests(categories: cats, selectedIds: c.selectedIds))
            }
        case .newsHiddenChannels(let request):
            guard let attempt = request["attempt"]?.asInt else { return nil }
            let query = request["query"]?.asString ?? "", offset = request["offset"]?.asString ?? "", avatar = hooks.avatarName
            return combineLatest(engine.feed.hiddenChannels(query: query.isEmpty ? nil : query, offset: offset, limit: 50), hooks.visibility) |> map { page, visibility in
                guard let page else { return LoomAppDataUpdate(LoomAppData.newsHiddenChannels(attempt: attempt, items: [], nextOffset: nil, count: 0, failed: true)) }
                let visible = page.items.filter { visibility.isVisible($0.peer.id) }
                let items = visible.map { LoomAppData.newsHiddenChannel(peerId: $0.peer.id.toInt64(), title: LoomTelegramReadHooks.current.peerDisplayTitle($0.peer._asPeer()), avatar: avatar($0.peer.id), username: $0.peer.addressName ?? "") }
                return LoomAppDataUpdate(LoomAppData.newsHiddenChannels(attempt: attempt, items: items, nextOffset: page.nextOffset, count: page.count, failed: false), native: visible.map { $0.peer._asPeer() })
            }
        default: return nil
        }
    }

    func newsSettingsPerform(_ requestAction: LoomActionRequest, _ call: LoomCall) -> Bool {
        let host = hooks.newsSettings(call)
        switch requestAction.fields {
        case .setNewsArchive(let inputInclude): host?.setArchive(inputInclude)
        case .setNewsFolders(let inputIds): host?.setFolders(inputIds.map(Int32.init(clamping:)))
        case .setNewsTranslation(let inputLanguage, let inputExceptions): _ = engine.feed.setForYouTranslation(toLanguage: inputLanguage, doNotTranslateLanguages: (inputExceptions).compactMap(\.asString)).startStandalone()
        case .setNewsChannelHidden(let raw, let hidden):
            _ = (engine.feed.setChannelHidden(peerId: PeerId(Int64(raw)), hidden: hidden) |> deliverOnMainQueue).startStandalone(error: { error in
                call.send("hiddenResult", [.int(raw), .bool(hidden), .string(error == .hiddenChannelsLimit ? "limit" : "generic")])
            }, completed: {
                if !hidden { host?.restoreChannel(Int64(raw)) }
                call.send("hiddenResult", [.int(raw), .bool(hidden), .null])
            })
        case .setNewsView(let inputMode): host?.setView(inputMode)
        case .setNewsInterests(let inputIds): _ = (engine.feed.setInterestCategories(ids: inputIds.map(Int32.init(clamping:))) |> `catch` { _ -> Signal<Never, NoError> in .complete() }).startStandalone()
        default: return false
        }
        return true
    }

    func refreshNewsInterests(_ call: LoomCall) { complete(call, engine.feed.refreshInterestCategories()) }

    func newsFeedObserve(_ requestRead: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> (() -> Void)? {
        guard let host = hooks.newsFeed(call) else { return nil }
        if case let .newsSearchResults(payload, count, delayInterval) = requestRead.fields {
            guard let request = payload, let query = request["query"]?.asString, !query.isEmpty,
                  let attempt = request["attempt"]?.asInt,
                  let limit = Int32(exactly: count), limit > 0,
                  delayInterval >= 0, delayInterval.isFinite else { return {} }
            let engine = self.engine
            let search = (Signal<[EngineFeedEntry]?, NoError>.complete() |> delay(delayInterval, queue: .mainQueue()) |> then(engine.feed.searchForYouPosts(query: query, limit: limit)))
                |> mapToSignal { entries -> Signal<([EngineFeedEntry]?, [MessageId: Message], [PeerId: Peer]), NoError> in
                    guard let entries else { return .single((nil, [:], [:])) }
                    if entries.isEmpty { return .single(([], [:], [:])) }
                    let ids = entries.flatMap { $0.messageIds }
                    let peerIds = Set(ids.map(\.peerId))
                    let messages = engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Messages(ids: Set(ids)))
                    let peers = engine.data.subscribe(EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }))
                    return combineLatest(messages, peers) |> map { m, p in
                        (entries, m.mapValues { $0._asMessage() }, p.compactMapValues { $0?._asPeer() })
                    }
                }
            return (search |> deliverOnMainQueue).startStrict(next: { entries, messages, peers in
                if let value = host.receiveSearch(query, entries, messages, peers, attempt) { emit(value) }
            }).dispose
        }
        return requestRead.observe(host.observe, call, emit)
    }

    func newsFeedPerform(_ requestAction: LoomActionRequest, _ call: LoomCall) -> Bool {
        hooks.newsFeed(call).map { requestAction.perform($0.perform, call) } ?? false
    }

    func newsListJoin(_ requestWrite: LoomWriteRequest, _ call: LoomCall) {
        guard case .newsListJoin(let key, let inputForNews) = requestWrite.fields else { return }
        guard let target = hooks.newsFeed(call)?.joinTarget(key) else { return call.fail("cancelled") }
        let peerId = PeerId(target.peerId), title = Value.string(target.title), forNews = inputForNews, engine = self.engine
        let request = engine.peers.joinChannel(peerId: peerId, hash: nil, forNews: forNews) |> take(1)
            |> mapToSignal { result -> Signal<Value, JoinChannelError> in
                guard case .joined = result else { return .single(.null) }
                if forNews { return .single(title) }
                return engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: nil, muteInterval: PeerMuteRules.Change.forever.muteInterval)
                    |> castError(JoinChannelError.self) |> map { _ in title } |> then(.single(title)) |> take(1)
            }
        call.waiveTimeout()
        call.onCancel((request |> deliverOnMainQueue).start(next: { call.reply($0) }, error: {
            if case .inviteRequestSent = $0 { call.fail("requested") } else { call.fail("failed") }
        }).dispose)
    }
}
