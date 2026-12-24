import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountHooks {
    public typealias CommunityFeed = (TelegramCommunity?, CachedCommunityData?, [PeerId: EnginePeer], Set<PeerId>, Set<PeerId>, LoomRecord, (EnginePeer) -> LoomRecord)
    public typealias CommunityDialogs = (id: PeerId, feed: Signal<CommunityFeed, NoError>,
                                        previous: ([Value], String, Bool, String) -> (SearchMessagesResult, SearchMessagesState, Int)?,
                                        cache: (SearchMessagesResult, SearchMessagesState, Int) -> Void, message: (Message) -> Value,
                                        peer: (PeerId) -> EnginePeer?, admin: () -> Bool, remember: (PeerId, Bool) -> Signal<PeerId, NoError>, clock: () -> Value)
}

extension LoomAppDataAccountBackend {
    typealias Dialogs = LoomAppDataAccountHooks.CommunityDialogs
    func communityFeed(_ source: Dialogs) -> AppDataSignal {
        source.feed |> map { data in
            let (community, cached, peers, hidden, visiblePrivate, defaults, row) = data, links = cached?.linkedPeers ?? []
            var avatars: [Peer] = []
            let chats = links.compactMap { link -> Value? in
                let id = link.peerId, canUnhide = visiblePrivate.contains(id)
                guard canUnhide || !hidden.contains(id), let peer = peers[id] else { return nil }
                avatars.append(peer._asPeer())
                let member = if case let .channel(channel) = peer, case .member = channel.participationStatus { true } else { false }
                return .record(row(peer).merging(["member": .bool(member), "bot": .bool((peer._asPeer() as? TelegramUser)?.botInfo != nil),
                    "canViewHistory": .bool(link.canViewHistory), "hasAddress": .bool(peer.addressName != nil),
                    "linkVisible": link.visible.map(Value.bool) ?? .null, "canUnhide": .bool(canUnhide)]))
            }
            let fields = defaults.merging(["ready": true, "items": .list(chats), "title": .optionalString(community?.title),
                "isCreator": .bool(community?.flags.contains(.isCreator) == true), "hasAdminRights": .bool(community?.adminRights != nil),
                "bansLinkManagement": .bool(community?.defaultBannedRights?.flags.contains(.banManageLinkedPeers) == true),
                "linkedCount": .int(links.count), "pending": .optionalInt(cached?.pendingRequests), "collapsed": community?.collapsedInDialogs.map(Value.bool) ?? .null])
            return LoomAppDataUpdate(.record(fields), native: avatars)
        }
    }
    func communitySearch(_ source: Dialogs, _ requestRead: LoomReadRequest) -> AppDataSignal {
        guard case .searchCommunity(let inputActive, let inputQuery, let inputPeer, let inputTagged, let inputPage, let inputFilter, let inputMessageSource) = requestRead.fields else { return .single(.emptyUpdate) }
        let peer = LoomAppDataRecords.peerId(inputPeer)
        guard inputActive else {
            _ = source.previous([], "", false, "")
            return .single(LoomAppDataUpdate(["peers": [], "messages": [], "loading": false, "completed": .null, "clock": source.clock()]))
        }
        let query = inputQuery, tagged = inputTagged, page = inputPage, filter = inputFilter
        let scope: TelegramSearchPeersScope = switch inputMessageSource {
        case "private": .privateChats
        case "groups": .groups
        case "channels": .channels
        default: .everywhere
        }
        let tags: [String: MessageTags] = ["photos": .photo, "videos": .video, "links": .webPage, "music": .music, "voice": .voiceOrInstantVideo, "gif": .gif, "files": .file]
        let tag = tags[filter], previous = source.previous([Value.string(inputQuery), Value.string(inputPeer), Value.bool(inputTagged), Value.string(inputFilter), Value.string(inputMessageSource)], query, tagged, filter), engine = self.engine
        let peers: Signal<[EnginePeer], NoError>
        if tagged || tag != nil { peers = .single([]) } else {
            peers = engine.data.subscribe(EngineItem.Peer.CachedData(id: source.id)) |> map { ($0 as? CachedCommunityData)?.linkedPeers.map(\.peerId) ?? [] }
            |> distinctUntilChanged |> mapToSignal { ids -> Signal<[EnginePeer], NoError> in
                guard !ids.isEmpty else { return .single([]) }
                let requests = EngineDataList(ids.map(EngineItem.Peer.Peer.init(id:)))
                return engine.data.subscribe(requests) |> map { $0.compactMap { $0 } }
            }
        }
        typealias Page = (result: SearchMessagesResult?, loading: Bool)
        let messages: Signal<Page, NoError>
        if query.isEmpty && tag == nil { messages = .single((nil, false)) } else if let previous, page <= previous.2 || previous.0.completed {
            messages = .single((previous.0, false))
        } else {
            let request: Signal<(SearchMessagesResult, SearchMessagesState), NoError>
            if filter == "publicPosts" {
                let hashtag = query.replacingOccurrences(of: "[#$]", with: "", options: .regularExpression)
                request = engine.messages.searchHashtagPosts(hashtag: hashtag, state: previous?.1, limit: 100)
            } else {
                let location: SearchMessagesLocation
                if let peer, !tagged || filter == "thisChat" || filter == "chats" {
                    location = .peer(peerId: peer, fromId: nil, tags: tag, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
                } else { location = .general(scope: scope, groupId: nil, tags: tag, minDate: nil, maxDate: nil, folderId: nil, communityId: tagged ? nil : source.id) }
                request = engine.messages.searchMessages(location: location, query: query, state: previous?.1)
            }
            messages = .single((previous?.0, true)) |> then(request |> delay(0.2, queue: .mainQueue()) |> map { result, state -> Page in
                source.cache(result, state, page)
                return (result, false)
            })
        }
        let avatar = hooks.avatarName
        return combineLatest(queue: .mainQueue(), peers, messages, hooks.visibility) |> map { peers, page, visibility in
            let contacts = peers.filter { visibility.isVisible($0.id) }, matches = page.result?.messages.filter { visibility.isVisible($0) } ?? []
            let images = contacts.map { $0._asPeer() } + matches.compactMap { $0.peers[$0.id.peerId] }
            let names = contacts.map { peer -> Value in ["id": .peerKey(peer.id), "title": .string(peer._asPeer().displayTitle), "avatar": .string(avatar(peer.id))] }
            return LoomAppDataUpdate(["peers": .list(names), "messages": .list(matches.map(source.message)), "loading": .bool(page.loading),
                                      "completed": page.result.map { .bool($0.completed) } ?? .null, "clock": source.clock()], native: images)
        }
    }
}

final class LoomAppDataCommunityEditStore {
    struct Upload: Equatable { var progress: Double, image: String? }
    private var uploads: [PeerId: ValuePromise<Upload?>] = [:]
    let tasks = DisposableDict<String>()
    var latestLinks: [PeerId: [PeerId]] = [:]
    deinit { tasks.dispose() }
    func uploadSignal(for id: PeerId) -> Signal<Upload?, NoError> { promise(for: id).get() }
    func setUpload(for id: PeerId, _ value: Upload?) { promise(for: id).set(value) }
    private func promise(for id: PeerId) -> ValuePromise<Upload?> {
        if let existing = uploads[id] { return existing }
        let p = ValuePromise<Upload?>(nil, ignoreRepeated: true)
        uploads[id] = p
        return p
    }
}

extension LoomAppDataAccountBackend {
    private static func communityMemberCount(_ cachedData: CachedPeerData?) -> Int32? {
        if let channel = cachedData as? CachedChannelData { return channel.participantsSummary.memberCount }
        if let group = cachedData as? CachedGroupData, let participants = group.participants { return Int32(participants.participants.count) }
        return nil
    }

    private func communityMessages(_ peerId: PeerId) -> Signal<[Message], NoError> {
        let ignored = Set(Namespaces.Message.allNonRegular).union(Namespaces.Message.allEphemeral)
        return engine.account.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 10, clipHoles: false, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: Set(), tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .not(ignored), orderStatistics: []) |> map { view, _, _ in
            guard let last = view.entries.last?.message else { return [] }
            guard let group = last.groupingKey else { return [last] }
            return view.entries.map(\.message).filter { $0.groupingKey == group }
        }
    }

    private func communityLinkedData<Extra>(_ communityId: PeerId, everyMemberCount: Bool, emptyExtra: Extra, extra: @escaping ([PeerId]) -> Signal<Extra, NoError>) -> Signal<(TelegramCommunity?, CachedCommunityData?, [PeerId: EnginePeer], [PeerId: Int32], Extra), NoError> {
        engine.account.viewTracker.forceUpdateCachedPeerData(peerId: communityId)
        let peer = engine.data.subscribe(EngineItem.Peer.Peer(id: communityId))
        let cached = engine.data.subscribe(EngineItem.Peer.CachedData(id: communityId)) |> map { $0 as? CachedCommunityData }
        let linked = cached |> map { $0?.linkedPeers.map(\.peerId) ?? [] } |> distinctUntilChanged |> mapToSignal { [engine] ids -> Signal<([PeerId: EnginePeer], [PeerId: Int32], Extra), NoError> in
            guard !ids.isEmpty else { return .single(([:], [:], emptyExtra)) }
            if everyMemberCount { ids.forEach { engine.account.viewTracker.forceUpdateCachedPeerData(peerId: $0) } }
            let peers = engine.data.subscribe(EngineDataMap(ids.map(EngineItem.Peer.Peer.init)))
            let data = engine.data.subscribe(EngineDataMap(ids.map(EngineItem.Peer.CachedData.init)))
            return combineLatest(peers, data, extra(ids)) |> map { p, d, ex in
                (p.compactMapValues { $0 }, d.compactMapValues { Self.communityMemberCount($0) }, ex)
            }
        }
        let requests = CommunityMemberCountRequests()
        return combineLatest(peer, cached, linked) |> beforeNext { [engine] _, data, linked in
            guard !everyMemberCount else { return }
            requests.next(data, peers: linked.0).forEach { engine.account.viewTracker.forceUpdateCachedPeerData(peerId: $0) }
        } |> map { peer, data, linked in
            let community: TelegramCommunity? = if case let .community(value) = peer { value } else { nil }
            return (community, data, linked.0, linked.1, linked.2)
        }
    }

    func communityView(_ id: PeerId) -> AppDataSignal {
        let previewFn = hooks.communityPreview, listDate = hooks.listDate, clock = { [weak context = hooks.context] in context?.timeDifference ?? 0 }, store = communityEditStore
        let engine = engine
        let signal = communityLinkedData(id, everyMemberCount: false, emptyExtra: [PeerId: ([Message], EnginePeerReadCounters)]()) { [weak self] ids in
            guard let self else { return .single([:]) }
            return combineLatest(ids.map { pid in
                combineLatest(self.communityMessages(pid), engine.data.subscribe(EngineItem.Messages.PeerReadCounters(id: pid)))
            }) |> map { Dictionary(zip(ids, $0), uniquingKeysWith: { first, _ in first }) }
        }
        return signal |> deliverOnMainQueue |> map { community, cached, peers, memberCounts, previews in
            store.latestLinks[id] = cached?.linkedPeers.map(\.peerId) ?? []
            let chats: [Value] = (cached?.linkedPeers ?? []).map { link in
                guard let peer = peers[link.peerId] else { return .null }
                let preview = previews[link.peerId], messages = preview?.0 ?? []
                let timestamp = messages.first?.timestamp
                let date = timestamp.map { listDate(Int32(clamping: Int64(Double($0) - clock()))) }
                var participation: Int32?
                if case let .channel(channel) = peer { participation = channel.participationStatus.rawValue }
                let botWebApp: Bool? = if case let .user(u) = peer { u.botInfo?.flags.contains(.hasWebApp) } else { nil }
                let title: String = switch peer {
                case let .user(u): [u.firstName, u.lastName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
                case let .legacyGroup(g): g.title
                case let .channel(c): c.title
                case let .community(c): c.title
                case .secretChat: ""
                }
                let best = messages.first(where: { !$0.text.isEmpty }) ?? messages.first
                return [
                    "id": .peerKey(peer.id), "title": .string(title), "participation": .optionalInt(participation),
                    "botHasWebApp": botWebApp.map(Value.bool) ?? .null, "addressName": .optionalString(peer.addressName),
                    "canViewHistory": .bool(link.canViewHistory), "visible": link.visible.map(Value.bool) ?? .null,
                    "members": .optionalInt(memberCounts[peer.id]), "preview": best.map { previewFn($0, messages.count, peer) } ?? .null,
                    "timestamp": .optionalInt(timestamp), "date": .optionalString(date),
                    "unread": .optionalInt(preview?.1.count), "markedUnread": preview.map { .bool($0.1.markedUnread) } ?? .null,
                    "muted": preview.map { .bool($0.1.isMuted) } ?? .null,
                ]
            }
            let value: Value = [
                "title": .optionalString(community?.title), "admin": community.map { .bool($0.hasPermission(.manageLinkedPeers)) } ?? .null,
                "collapsed": community?.collapsedInDialogs.map(Value.bool) ?? .null, "pending": .optionalInt(cached?.pendingRequests),
                "chats": .list(chats),
            ]
            return LoomAppDataUpdate(value, native: peers.values.map { $0._asPeer() })
        }
    }

    func communityEdit(_ id: PeerId) -> AppDataSignal {
        let store = communityEditStore, locRev = hooks.localizationRevision
        let records = LoomAppDataRecords(accountPeerId: engine.account.peerId, avatarName: hooks.avatarName, entityRecords: hooks.entityRecords)
        let data = communityLinkedData(id, everyMemberCount: true, emptyExtra: ()) { _ in .single(()) }
        let config = engine.data.subscribe(EngineItem.Configuration.App())
        return combineLatest(data, store.uploadSignal(for: id), config) |> deliverOnMainQueue |> map { data, upload, config in
            let (community, cached, peers, memberCounts, _) = data
            store.latestLinks[id] = cached?.linkedPeers.map(\.peerId) ?? []
            let limit = (config.data?["community_peers_limit"] as? Double).map(Int.init) ?? 100
            let value: Value = [
                "community": community.map { c -> Value in [
                    "id": .peerKey(c.id), "title": .string(c.title), "photoCount": .int(c.photo.count),
                    "adminRights": .optionalInt(c.adminRights?.rights.rawValue), "isCreator": .bool(c.flags.contains(.isCreator)),
                    "banManageLinkedPeers": (c.defaultBannedRights?.flags.contains(.banManageLinkedPeers)).map(Value.bool) ?? .null,
                ] } ?? .null,
                "cached": cached.map { d -> Value in [
                    "adminsCount": .optionalInt(d.adminsCount), "pendingRequests": .optionalInt(d.pendingRequests), "kickedCount": .optionalInt(d.kickedCount),
                    "links": .list(d.linkedPeers.compactMap { link in
                        guard let peer = peers[link.peerId] else { return nil }
                        return records.namedPeer(peer, id: peer.id.toInt64(), fields: [
                            "visible": link.visible.map(Value.bool) ?? .null, "memberCount": .optionalInt(memberCounts[peer.id]),
                        ])
                    }),
                ] } ?? .null,
                "upload": upload.map { ["progress": .double($0.progress), "image": .optionalString($0.image)] } ?? .null,
                "limit": .int(limit), "localizationRevision": .int(locRev()),
            ]
            return LoomAppDataUpdate(value, native: peers.values.map { $0._asPeer() } + [community].compactMap { $0 })
        }
    }

    func setCommunityCollapsed(_ id: PeerId, collapsed: Bool, _ call: LoomCall) {
        complete(call, engine.peers.toggleCommunityCollapsedInDialogs(communityId: id, collapsed: collapsed))
    }

    func setCommunityLink(_ id: PeerId, peerId: PeerId, visible: Bool?, _ call: LoomCall) {
        let action: CommunityPeerLinkAction = visible.map { .link(visible: $0) } ?? .unlink
        let engine = engine
        complete(call, engine.peers.toggleCommunityPeerLink(communityId: id, peerId: peerId, action: action) |> afterCompleted {
            engine.account.viewTracker.forceUpdateCachedPeerData(peerId: id)
        })
    }

    func saveCommunity(_ id: PeerId, title: String?, adminsOnly: Bool?, _ call: LoomCall) {
        let engine = engine
        let signal = engine.data.get(EngineItem.Peer.Peer(id: id)) |> mapToSignal { peer -> Signal<Bool, NoError> in
            guard case let .community(community)? = peer else { return .single(false) }
            let titleResult: Signal<Bool, NoError> = if let title, title != community.title {
                ((engine.peers.updatePeerTitle(peerId: id, title: title) |> mapToSignal { _ in Signal<Bool, UpdatePeerTitleError>.complete() } |> then(.single(true))) |> `catch` { _ in .single(false) })
            } else { .single(true) }
            return titleResult |> mapToSignal { success -> Signal<Bool, NoError> in
                guard success, let adminsOnly else { return .single(success) }
                var flags = community.defaultBannedRights?.flags ?? []
                if adminsOnly { flags.insert(.banManageLinkedPeers) } else { flags.remove(.banManageLinkedPeers) }
                let rights = TelegramChatBannedRights(flags: flags, untilDate: community.defaultBannedRights?.untilDate ?? Int32.max)
                let confirmed = engine.data.get(EngineItem.Peer.Peer(id: id)) |> map { updated in
                    guard case let .community(value)? = updated else { return false }
                    return (value.defaultBannedRights?.flags.contains(.banManageLinkedPeers) == true) == adminsOnly
                }
                return (engine.peers.updateDefaultChannelMemberBannedRights(peerId: id, rights: rights) |> map { (_: Never) -> Bool in }) |> then(confirmed)
            }
        }
        call.onCancel((signal |> deliverOnMainQueue).start(next: { ok in if ok { call.reply() } else { call.fail("failed") } }).dispose)
    }

    func deleteCommunity(_ id: PeerId, _ call: LoomCall) {
        let engine = engine
        let signal = engine.data.get(EngineItem.Peer.Peer(id: id)) |> castError(DeleteChannelError.self) |> mapToSignal { peer -> Signal<Void, DeleteChannelError> in
            guard case let .community(c)? = peer, c.flags.contains(.isCreator) else { return .fail(.generic) }
            return engine.peers.deleteChannel(peerId: id) |> afterCompleted { _ = engine.peers.joinedCommunities().start() }
        }
        complete(call, signal)
    }

    func pickCommunityChatAction(_ id: PeerId, title: String, event: String, _ call: LoomCall) {
        let excluded = communityEditStore.latestLinks[id] ?? []
        communityEditStore.tasks.set(hooks.pickCommunityChat(title, excluded, event, call), forKey: "picker:\(id.toInt64())")
    }

    func pickCommunityPhotoAction(_ id: PeerId, event: String, _ call: LoomCall) {
        let store = communityEditStore, key = "photo:\(id.toInt64())"
        let disposable = hooks.pickPeerPhoto(id, call, { progress, image in
            store.setUpload(for: id, .init(progress: progress, image: image))
        }, {
            store.setUpload(for: id, nil)
        }, {
            store.setUpload(for: id, nil)
            call.send(event, [])
        })
        store.tasks.set(disposable, forKey: key)
    }

    func cancelCommunityPhotoAction(_ id: PeerId) {
        communityEditStore.tasks.set(nil, forKey: "photo:\(id.toInt64())")
        communityEditStore.setUpload(for: id, nil)
    }
}
