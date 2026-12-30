import InputDataUI
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

final class ChannelSettingsPage: LoomBoundLibrary, LoomPageBackend {
    private let context: (any AccountContextProtocol)?
    private var shown: [EnginePeer] = []

    init?(_ arguments: LoomScreenArguments) {
        context = arguments.context
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard let context, context.account === backend.engine.account, case let .previewEmojiPack(inputId, remove) = action.fields else { return false }
        guard let id = Int64(inputId), let entry = backend.emojiPackInfo(id) else { return true }
        context.showStickerPacks([.emoji(.id(id: entry.info.id.id, accessHash: entry.info.accessHash))], mode: remove ? .groupRemove : .groupSet) {
            call.send("previewApplied", [entry.value, .bool(remove)])
        }
        return true
    }

    static func forumRecord(_ peer: EnginePeer?) -> Value {
        var channel: Value = .null, legacy = false, migration: Value = .null
        switch peer {
        case let .channel(value)?:
            channel = [
                "isForum": .bool(value.flags.contains(.isForum)), "displayForumAsSidebar": .bool(value.flags.contains(.displayForumAsSidebar)),
                "displayForumAsTabs": .bool(value.flags.contains(.displayForumAsTabs)), "canManageTopics": .bool(value.hasPermission(.manageTopics)),
            ]
        case let .legacyGroup(group)?:
            (legacy, migration) = (true, group.migrationReference.map { .peerKey($0.peerId) } ?? .null)
        default: break
        }
        return ["ready": true, "channel": channel, "legacy": .bool(legacy), "migrationId": migration]
    }

    static func observeForum(_ key: String, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard let id = backend.peerId(key) else { return nil }
        let updates = backend.visible(id, backend.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: id))
            |> map { LoomAppDataUpdate(forumRecord($0)) }
            |> distinctUntilChanged(isEqual: { $0.value == $1.value }))
        return (updates |> deliverOnMainQueue).start(next: emit).dispose
    }

    static func refreshedChannel(_ engine: TelegramEngine, _ id: EnginePeer.Id) -> Signal<EnginePeer?, NoError> {
        engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> mapToSignal { chat -> Signal<EnginePeer?, NoError> in
            let reference = chat.flatMap { PeerReference($0._asPeer()) } ?? .channel(id: id.id._internalGetInt64Value(), accessHash: 0)
            return engine.peers.updatedRemotePeer(peer: reference) |> map(Optional.some) |> `catch` { _ in .single(nil) }
        } |> then(.single(nil)) |> take(1)
    }

    static func confirmedDirectPrice(_ link: EnginePeer.Id?, stars: Int, fetch: (EnginePeer.Id) -> Signal<EnginePeer?, NoError>) -> Signal<Bool, NoError> {
        (link.map(fetch) ?? .single(nil)) |> map { peer in
            guard case let .channel(chat)? = peer, chat.id == link else { return false }
            return (chat.sendPaidMessageStars?.value ?? 0) == Int64(stars)
        } |> then(.single(false)) |> take(1)
    }

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        let engine = backend.engine, visibility = backend.hooks.visibility, updates: AppDataSignal
        switch read.fields {
        case .discussionCandidates:
            let groups = engine.peers.availableGroupsForChannelDiscussion() |> deliverOnMainQueue |> `catch` { _ -> Signal<[EnginePeer], NoError> in
                call.send("candidatesFailed", [])
                return .single([])
            }
            updates = combineLatest(groups, visibility) |> map { groups, visibility in
                let peers = groups.map { $0._asPeer() }.filter { visibility.isVisible($0.id) }
                return LoomAppDataUpdate(.list(peers.map { .peerKey($0.id) }), native: peers)
            }
        case let .discussionLink(key):
            guard let id = backend.peerId(key) else { return nil }
            updates = backend.visible(id, combineLatest(engine.loomProfileView(peerId: id), visibility) |> map { view, visibility in
                let main = peerViewMainPeer(view) as? TelegramChannel
                let linked = (view.cachedData as? CachedChannelData)?.linkedDiscussionPeerId.peerId.flatMap { visibility.isVisible($0) ? view.peers[$0] : nil }, channel = linked as? TelegramChannel
                return LoomAppDataUpdate(["id": .string(linked.map { String($0.id.toInt64()) } ?? ""), "channel": .bool(channel?.isChannel == true),
                                          "mainCanPin": .bool(main?.hasPermission(.pinMessages) == true), "linkedCanPin": .bool(channel?.hasPermission(.pinMessages) == true)], native: linked.map { [$0] })
            } |> distinctUntilChanged(isEqual: { $0.value == $1.value }))
        case let .searchEmojiPacks(query):
            updates = engine.stickers.searchEmojiSetsRemotely(query: query) |> map { result in
                backend.packUpdate { pack in
                    var seen = Set<EngineItemCollectionId>()
                    let items = result.infos.compactMap { id, rawInfo, rawItem, _ -> Value? in
                        guard let info = rawInfo as? StickerPackCollectionInfo, let item = rawItem as? StickerPackItem, seen.insert(id).inserted else { return nil }
                        return pack(info, item, info.count)
                    }
                    return ["query": .string(query), "items": .list(items)]
                }
            }
        case let .forum(key):
            return Self.observeForum(key, backend, emit)
        case let .groupStickerPack(key):
            guard let id = backend.peerId(key) else { return nil }
            updates = backend.visible(id, engine.peers.peerSpecificStickerPack(peerId: id) |> map { data in
                backend.packUpdate { pack in
                    let value = data.packInfo.map { info, items in pack(info._parse(), items.first as? StickerPackItem, Int32(items.count)) }
                    return ["ready": true, "pack": value ?? .null]
                }
            })
        case .inactiveChannels:
            return combineLatest(queue: .mainQueue(), engine.peers.inactiveChannelList(), visibility |> take(1)).start(next: { [weak self] channels, visibility in
                let channels = channels.filter { visibility.isVisible($0.peer.id) }, peers = channels.map(\.peer)
                self?.shown = peers
                emit(LoomAppDataUpdate(.list(channels.map { channel in
                    LoomAppDataInviteRecords.peerName(channel.peer, id: channel.peer.id.toInt64(), avatar: channel.peer.id.avatarName, fields: ["lastActivityDate": .integer(channel.lastActivityDate)])
                }), native: peers.map { $0._asPeer() }))
            }).dispose
        default: return nil
        }
        return (updates |> deliverOnMainQueue).start(next: emit).dispose
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        let engine = backend.engine, peers = engine.peers
        if case let .leaveChannels(ids) = write.fields {
            let left = shown.filter { ids.contains(.peerKey($0.id)) }
            guard !left.isEmpty else {
                call.fail("failed")
                return true
            }
            let held = backend.hooks.analytics(call)()
            call.complete(peers.ensurePeersAreLocallyAvailable(peers: left) |> then(peers.removePeerChats(peerIds: left.map(\.id))) |> afterDisposed { withExtendedLifetime(held) {} })
            return true
        }
        let peerKey: String
        switch write.fields {
        case let .setDiscussionLink(key, _, _), let .setGroupStickerPack(key, _), let .convertToBroadcastGroup(key), let .setDirectMessages(key, _, _): peerKey = key
        default: return false
        }
        guard let id = backend.peerId(peerKey) else {
            if case .setDiscussionLink = write.fields { return false }
            call.fail("invalid")
            return true
        }
        if case .setDiscussionLink = write.fields {} else { call.waiveTimeout() }
        backend.whenVisible(id, otherwise: { call.fail("hidden") }) {
            switch write.fields {
            case let .setDiscussionLink(_, groupKey, makesHistoryVisible):
                let group = backend.peerId(groupKey), signal: Signal<Bool, Value>
                func failure(_ reason: Value, _ group: EnginePeer.Id?) -> Value { ["reason": reason, "group": .string(group.map { String($0.toInt64()) } ?? "")] }
                func link(_ group: EnginePeer.Id?) -> Signal<Bool, Value> {
                    peers.updateGroupDiscussionForChannel(channelId: id, groupId: group) |> mapError { error in
                        switch error {
                        case .groupHistoryIsCurrentlyPrivate: return failure("privateHistory", group)
                        case .hasNotPermissions: return failure("noPermission", group)
                        default: return failure("error", group)
                        }
                    }
                }
                if let group, group.namespace == Namespaces.Peer.CloudGroup {
                    signal = peers.convertGroupToSupergroup(peerId: group) |> mapError { failure($0 == .tooManyChannels ? "channelLimit" : "error", group) } |> mapToSignal(link)
                } else if makesHistoryVisible, let group {
                    signal = peers.updateChannelHistoryAvailabilitySettingsInteractively(peerId: group, historyAvailableForNewMembers: true)
                        |> mapError { failure($0 == .hasNotPermissions ? "noPermission" : "error", group) } |> mapToSignal { _ in link(group) }
                } else {
                    signal = link(group)
                }
                backend.whenVisible(group ?? id, otherwise: { call.fail(failure("error", nil)) }) { call.complete(signal, value: Value.bool, error: { $0 }) }
            case let .setGroupStickerPack(_, inputId):
                let packKey = inputId ?? ""
                let info = Int64(packKey).flatMap(backend.stickerPackInfo)
                guard packKey.isEmpty || info != nil else { return call.fail("invalid") }
                backend.complete(call, peers.updateGroupSpecificStickerset(peerId: id, info: info))
            case .convertToBroadcastGroup:
                backend.complete(call, convertGroupToGigagroup(account: engine.account, peerId: id))
            case let .setDirectMessages(_, enabled, stars):
                let save = peers.updateChannelPaidMessagesStars(peerId: id, stars: stars == 0 ? nil : StarsAmount(value: Int64(stars), nanos: 0), broadcastMessagesAllowed: enabled)
                let request = save |> map { (_: Never) -> EnginePeer? in } |> then(Self.refreshedChannel(engine, id)) |> mapToSignal { peer -> Signal<Bool, NoError> in
                    guard case let .channel(channel)? = peer, case let .broadcast(info) = channel.info, info.flags.contains(.hasMonoforum) == enabled else { return .single(false) }
                    return enabled ? Self.confirmedDirectPrice(channel.linkedMonoforumId, stars: stars) { Self.refreshedChannel(engine, $0) } : .single(true)
                }
                backend.complete(call, request |> castError(Void.self) |> mapToSignal { matches -> Signal<Void, Void> in matches ? .complete() : .fail(Void()) })
            default: break
            }
        }
        return true
    }
}
