import ChatModeTypes
import FeatureNavigation
import FoundationUtils
import ImageDecodeXPC
import InAppSettings
import InputDataUI
import Localization
import LoomCore
import LoomTelegramAPI
import LoomUI
import Foundation
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMediaImages
import TelegramScreenBackend
import TelegramUtils

public func showCommunityView(_ context: any AccountContextProtocol, communityId: EnginePeer.Id) {
    _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: communityId)) |> deliverOnMainQueue).start(next: { peer in
        let community: TelegramCommunity? = if case let .community(value) = peer { value } else { nil }
        let canAddChats = community.map { $0.hasPermission(.manageLinkedPeers) || $0.defaultBannedRights?.flags.contains(.banManageLinkedPeers) != true } ?? false
        LoomScreens.present("community.view", context: context, native: ["communityId": communityId, "title": community?.title as Any, "canAddChats": canAddChats])
    })
}

public enum CommunityLoomScreens {
    public static func register() {
        AppActions.register(.featureShowCommunityView) { showCommunityView($0, communityId: $1) }
        AppActions.register(.featureCommunityViewSnapshot) { communityViewSnapshot(context: $0, communityId: $1.0, refresh: $1.1) }
    }
}

func communityViewSnapshot(context: any AccountContextProtocol, communityId: EnginePeer.Id, refresh: Bool, editing: Bool = false) -> Signal<CommunityViewSnapshot, NoError> {
    if refresh { context.account.viewTracker.forceUpdateCachedPeerData(peerId: communityId) }
    let peer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: communityId))
    let cached = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: communityId)) |> map { $0 as? CachedCommunityData }
    let linked = cached |> map { $0?.linkedPeers.map(\.peerId) ?? [] } |> distinctUntilChanged |> mapToSignal { ids -> Signal<([EnginePeer.Id: EnginePeer], [EnginePeer.Id: Int32], [EnginePeer.Id: CommunityViewPreview]), NoError> in
        guard !ids.isEmpty else { return .single(([:], [:], [:])) }
        if editing { ids.forEach { context.account.viewTracker.forceUpdateCachedPeerData(peerId: $0) } }
        let peers = context.engine.data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init)))
        let counts = context.engine.data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.ParticipantCount.init)))
        let defaults = context.engine.data.subscribe(TelegramEngine.EngineData.Item.NotificationSettings.Global()) |> map(PeerMuteRules.Defaults.init)
        let previews: Signal<[EnginePeer.Id: CommunityViewPreview], NoError> = editing ? .single([:]) : combineLatest(ids.map { id -> Signal<CommunityViewPreview, NoError> in
            let muted = combineLatest(context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: id)), context.engine.storedPeerNotificationSettings([id]), defaults) |> map { peer, settings, defaults in
                PeerMuteRules.isMuted(settings[id], peer: peer?._asPeer(), defaults: defaults, serverNow: PeerMuteRules.serverNow(timeDifference: context.timeDifference))
            }
            return combineLatest(context.engine.loomReadCommunityMessages(id), context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.PeerReadCounters(id: id)), muted, context.account.viewTracker.unseenPersonalMessagesAndReactionCount(peerId: id, threadId: nil))
                |> map { CommunityViewPreview(messages: $0, readCounters: $1, isMuted: $2, unseen: $3) }
        }) |> map { Dictionary(zip(ids, $0), uniquingKeysWith: { first, _ in first }) }
        return combineLatest(peers, counts, previews) |> map { ($0.compactMapValues { $0 }, $1.compactMapValues { $0.map(Int32.init) }, $2) }
    }
    let requests = refresh && !editing ? CommunityMemberCountRequests() : nil
    return combineLatest(peer, cached, linked) |> beforeNext { _, data, linked in
        requests?.next(data, peers: linked.0).forEach { context.account.viewTracker.forceUpdateCachedPeerData(peerId: $0) }
    } |> map { peer, data, linked in
        let community: TelegramCommunity? = if case let .community(value) = peer { value } else { nil }
        return CommunityViewSnapshot(community: community, cachedData: data, peers: linked.0, memberCounts: linked.1, previews: linked.2)
    }
}

final class CommunityHost: LoomBoundLibrary, LoomPageBackend {
    private final class Upload {
        let state = ValuePromise<Value>(.null, ignoreRepeated: true), task = MetaDisposable()
    }
    private static var uploads: [String: Upload] = [:]
    private let context: any AccountContextProtocol, id: EnginePeer.Id, key: String, upload: Upload, picker = MetaDisposable()
    private var links: [EnginePeer.Id] = [], requests: CommunityPeerLinkRequestsContext?
    private static let rights = Dictionary(uniqueKeysWithValues: [AdminRight.changeInfo, .manageLinkedPeers, .banUsers, .addAdmins].map { ($0.name, $0.flag) })

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let id = (arguments.state["communityId"] ?? arguments.state["peerId"]).flatMap(EnginePeer.Id.init(loomArgument:)) else { return nil }
        (self.context, self.id, key) = (context, id, "\(context.account.id.int64):\(id.toInt64())")
        upload = Self.uploads[key] ?? Upload()
    }

    deinit { picker.dispose() }

    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("page") { self } }

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        let values: Signal<LoomAppDataUpdate, NoError>
        switch read.fields {
        case .communityView:
            values = communityViewSnapshot(context: context, communityId: id, refresh: true) |> deliverOnMainQueue |> map { [weak self] in self?.overview($0) ?? .emptyUpdate }
        case .communityEdit:
            let limit = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.App()) |> map { ($0.data?["community_peers_limit"] as? Double).map(Int.init) ?? 100 }
            values = combineLatest(queue: .mainQueue(), communityViewSnapshot(context: context, communityId: id, refresh: true, editing: true), upload.state.get(), limit)
                |> map { [weak self] in self?.settings($0, $1, limit: $2) ?? .emptyUpdate }
        case .communities: return (communities(backend) |> deliverOnMainQueue).start(next: emit).dispose
        case let .communityRequests(_, revision): values = deferred { [weak self] in self?.joinRequests(backend, revision: revision) ?? .never() }
        case let .admins(_, limit):
            values = combineLatest(context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: id)), context.peerChannelMemberCategoriesContextsManager.members(id, .admins, limit), backend.hooks.visibility)
                |> map { LoomAppDataUpdate(Self.admins($0, $1, limit, $2.isVisible, backend)) } |> distinctUntilChanged(isEqual: { $0.value == $1.value })
        case let .memberCount(inputId):
            guard let target = backend.peerId(inputId) else { return nil }
            return (backend.visible(target, Signal { [engine = backend.engine] subscriber in
                engine.account.viewTracker.forceUpdateCachedPeerData(peerId: target)
                return (engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.ParticipantCount(id: target)) |> distinctUntilChanged).start(next: { subscriber.putNext(LoomAppDataUpdate($0.map(Value.int) ?? .null)) })
            }) |> deliverOnMainQueue).start(next: emit).dispose
        default: return nil
        }
        return (backend.visible(id, values) |> deliverOnMainQueue).start(next: emit).dispose
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        let step: () -> Void
        switch action.fields {
        case .refreshCommunity: step = { [context, id] in context.account.viewTracker.forceUpdateCachedPeerData(peerId: id) }
        case let .pickCommunityChat(_, title, event): step = { [weak self] in self?.pickChat(title, event, call) }
        case let .pickCommunityPhoto(_, event): step = { [weak self] in self?.pickPhoto(event, call) }
        case .cancelCommunityPhoto: step = { [upload, key] in upload.task.set(nil); Self.finish(upload, key) }
        case .moreCommunityRequests: step = { [weak self] in self?.requests?.loadMore() }
        default: return false
        }
        backend.whenVisible(id, step)
        return true
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        let peers = context.engine.peers, id = id, step: () -> Void
        let review = { [context] (request: Signal<Never, CommunityPeerRequestApprovalError>) in
            backend.complete(call, request |> afterCompleted { context.account.viewTracker.forceUpdateCachedPeerData(peerId: id) }, error: { String(describing: $0) })
        }
        switch write.fields {
        case let .setCommunityCollapsed(_, collapsed): step = { backend.complete(call, peers.toggleCommunityCollapsedInDialogs(communityId: id, collapsed: collapsed)) }
        case let .setCommunityLink(_, peerId, visible):
            guard let target = EnginePeer.Id(loomArgument: .string(peerId)) else { call.fail("invalid"); return true }
            step = { [context] in
                backend.complete(call, peers.toggleCommunityPeerLink(communityId: id, peerId: target, action: visible.map { .link(visible: $0) } ?? .unlink) |> afterCompleted {
                    context.account.viewTracker.forceUpdateCachedPeerData(peerId: id)
                })
            }
        case let .linkCommunity(community, peerId, visible):
            guard backend.peerId(community) == id, let target = backend.peerId(peerId) else { call.fail("invalid"); return true }
            step = {
                backend.whenVisible(target, otherwise: { call.fail("hidden") }) {
                    call.onCancel((peers.toggleCommunityPeerLink(communityId: id, peerId: target, action: .link(visible: visible)) |> deliverOnMainQueue).start(error: { error in
                        switch error {
                        case .requestCreated: call.reply(["status": "requested"])
                        case .peersTooMuch: call.fail("peersTooMuch")
                        case .adminRequired: call.fail("adminRequired")
                        case .generic: call.fail("failed")
                        case let .serverProvided(text): call.reply(["status": "rejected", "text": .string(text)])
                        }
                    }, completed: { call.reply(["status": "linked"]) }).dispose)
                }
            }
        case let .reviewAllCommunityRequests(_, approve): step = { review(peers.toggleAllCommunityPeerLinkRequestApproval(communityId: id, approve: approve)) }
        case let .reviewCommunityRequest(_, peer, approve):
            guard let target = backend.peerId(peer) else { call.fail("invalid"); return true }
            step = { backend.whenVisible(target, otherwise: { call.fail("hidden") }) { review(peers.toggleCommunityPeerLinkRequestApproval(communityId: id, peerId: target, approve: approve)) } }
        case let .saveCommunity(_, title, adminsOnly): step = { [weak self] in self?.save(title, adminsOnly, call) }
        case let .createCommunity(_, title, visible):
            step = { backend.complete(call, peers.createCommunity(title: title, about: nil, peerId: id, visible: visible), value: { .peerKey($0) }, error: { if case .adminRequired = $0 { "adminRequired" } else { "failed" } }) }
        case let .setCommunityAdmin(_, peer, value, wasAdmin):
            guard let member = backend.peerId(peer) else { call.fail("invalid"); return true }
            step = { [context] in backend.whenVisible(member, otherwise: { call.fail("hidden") }) {
                let current = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> castError(UpdateChannelAdminRightsError.self) |> mapToSignal { peer -> Signal<ChannelParticipantAdminInfo?, UpdateChannelAdminRightsError> in
                    guard case .community? = peer else { return .fail(.generic) }
                    return peers.fetchChannelParticipant(peerId: id, participantId: member) |> castError(UpdateChannelAdminRightsError.self) |> mapToSignal { participant in
                        guard case let .member(found, _, admin, _, _, _)? = participant else { return participant == nil && !wasAdmin ? .single(nil) : .fail(.generic) }
                        return found == member && wasAdmin == (admin != nil) ? .single(admin) : .fail(.generic)
                    }
                }
                let request = current |> mapToSignal { current in
                    let fields: LoomRecord = if case let .record(rights) = value { rights } else { [:] }
                    func flags(_ included: (Value?) -> Bool) -> TelegramChatAdminRightsFlags { TelegramChatAdminRightsFlags(Self.rights.filter { included(fields[$0.key]) }.map(\.value)) }
                    let rights = value == .null ? nil : mergedAdminRights(current, edited: flags { $0 == true || $0 == false }, chosen: flags { $0 == true })
                    return context.peerChannelMemberCategoriesContextsManager.updateMemberAdminRights(peerId: id, memberId: member, adminRights: rights, rank: nil, guardBotId: nil)
                }
                backend.complete(call, request, error: \.code)
            } }
        case .deleteCommunity:
            step = { [context] in
                backend.complete(call, context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> castError(DeleteChannelError.self) |> mapToSignal { peer -> Signal<Void, DeleteChannelError> in
                    guard case let .community(community)? = peer, community.flags.contains(.isCreator) else { return .fail(.generic) }
                    return peers.deleteChannel(peerId: id) |> afterCompleted { _ = peers.joinedCommunities().start() }
                })
            }
        default: return false
        }
        call.waiveTimeout()
        backend.whenVisible(id, otherwise: { call.fail("hidden") }, step)
        return true
    }

    private func communities(_ backend: LoomAppDataAccountBackend) -> Signal<LoomAppDataUpdate, NoError> {
        let engine = context.engine, visibility = backend.hooks.visibility
        return Signal { subscriber in
            let updates = combineLatest(engine.peers.updatedCommunitiesState(), visibility) |> map { state, visibility in (state.communityIds ?? []).filter(visibility.isVisible) } |> distinctUntilChanged |> deliverOnMainQueue |> mapToSignal { ids -> Signal<LoomAppDataUpdate, NoError> in
                guard !ids.isEmpty else { return .single(LoomAppDataUpdate(["ids": [], "details": [:]])) }
                let unique = Set(ids)
                unique.forEach { engine.account.viewTracker.forceUpdateCachedPeerData(peerId: $0) }
                return combineLatest(engine.data.subscribe(EngineDataMap(unique.map(TelegramEngine.EngineData.Item.Peer.Peer.init))), engine.data.subscribe(EngineDataMap(unique.map(TelegramEngine.EngineData.Item.Peer.CachedData.init)))) |> map { peers, cached in
                    var details = LoomRecord()
                    for id in unique {
                        guard case let .community(peer)? = peers[id] ?? nil else { continue }
                        let data = (cached[id] ?? nil) as? CachedCommunityData
                        details[String(id.toInt64())] = ["canManage": .bool(peer.hasPermission(.manageLinkedPeers)), "linkedCount": data.map { .int($0.linkedPeers.count) } ?? .null]
                    }
                    return LoomAppDataUpdate(["ids": .list(ids.map { .peerKey($0) }), "details": .record(details)])
                }
            }
            let work = updates.start(next: subscriber.putNext), refresh = engine.peers.joinedCommunities().start()
            return ActionDisposable { work.dispose(); refresh.dispose() }
        }
    }

    private func joinRequests(_ backend: LoomAppDataAccountBackend, revision: Int) -> Signal<LoomAppDataUpdate, NoError> {
        let engine = context.engine, id = id, requests = engine.peers.communityPeerLinkRequestsContext(communityId: id)
        self.requests = requests
        let rows = combineLatest(requests.state, backend.hooks.visibility) |> map { state, visibility in (state, state.requests.filter { visibility.isVisible($0.peerId) }, visibility) }
        let counts = rows |> map { _, requests, _ in Set(requests.map(\.peerId)) } |> distinctUntilChanged |> deliverOnMainQueue |> mapToSignal { ids -> Signal<[EnginePeer.Id: Int?], NoError> in
            guard !ids.isEmpty else { return .single([:]) }
            ids.forEach { engine.account.viewTracker.forceUpdateCachedPeerData(peerId: $0) }
            return engine.data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.ParticipantCount.init)))
        }
        return combineLatest(engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: id)), rows, counts) |> map { peer, rows, counts in
            let (state, requests, visibility) = rows
            let banned: Bool = if case let .community(community) = peer { community.defaultBannedRights?.flags.contains(.banManageLinkedPeers) == true } else { false }
            let peers = state.peers.filter { visibility.isVisible($0.key) }
            let name = { (peer: EnginePeer?) -> Value in peer.map { LoomAppDataInviteRecords.peerName($0, id: $0.id.toInt64(), avatar: nil, fields: [:]) } ?? .null }
            let values: [Value] = requests.map { ["id": .peerKey($0.peerId), "peer": name(peers[$0.peerId]), "requester": name(peers[$0.requestedBy]), "members": (counts[$0.peerId] ?? nil).map(Value.int) ?? .null, "visible": .bool($0.isVisible)] }
            return LoomAppDataUpdate(["revision": .int(revision), "hasLoadedOnce": .bool(state.hasLoadedOnce), "banManageLinkedPeers": .bool(banned), "hasMore": .bool(state.canLoadMore), "loading": .bool(state.isLoadingMore), "requests": .list(values)], native: peers.values.map { $0._asPeer() })
        }
    }

    private static func admins(_ peer: EnginePeer?, _ page: LoomAppDataAccountHooks.MemberPage, _ limit: Int, _ visible: (EnginePeer.Id) -> Bool, _ backend: LoomAppDataAccountBackend) -> Value {
        let canAdd: Bool = if case let .community(community)? = peer { community.hasPermission(.changeInfo) } else { false }
        var roles: [String: Value] = [:], ids: [Value] = []
        for item in page.participants.prefix(limit) where visible(item.peer.id) {
            let id = String(item.peer.id.toInt64())
            let (owner, info): (Bool, ChannelParticipantAdminInfo?) = if case let .member(_, _, admin, _, _, _) = item.participant { (false, admin) } else { (true, nil) }
            let promoter = info.flatMap { visible($0.promotedBy) ? item.peers[$0.promotedBy] : nil }
            ids.append(.string(id))
            roles[id] = .record(["creator": .bool(owner), "promoter": promoter.map { backend.peerRecord($0) } ?? .null, "rights": info.map { admin in .record(rights.mapValues { .bool(admin.rights.rights.contains($0)) }) } ?? .null])
        }
        return ["canAdd": .bool(canAdd), "loaded": .bool(!page.loading || !page.participants.isEmpty), "loading": .bool(page.loading), "more": .bool(limit < LoomAppData.maxPeerList && (page.more || page.participants.count > limit)), "ids": .list(ids), "roles": .record(roles)]
    }

    private func overview(_ data: CommunityViewSnapshot) -> LoomAppDataUpdate {
        let community = data.community
        links = data.cachedData?.linkedPeers.map(\.peerId) ?? []
        let chats: [Value] = (data.cachedData?.linkedPeers ?? []).map { link in
            guard let peer = data.peers[link.peerId] else { return .null }
            let preview = data.previews[link.peerId], messages = (preview?.messages ?? []).map { $0._asMessage() }
            let timestamp = messages.first?.timestamp
            let date = timestamp.map { DateUtils.string(forMessageListDate: Int32(clamping: Int64(Double($0) - context.timeDifference))) }
            var participation: Int32?
            if case let .channel(channel) = peer { participation = channel.participationStatus.rawValue }
            let botWebApp: Bool? = if case let .user(u) = peer { u.botInfo?.flags.contains(.hasWebApp) } else { nil }
            let title = peer._asPeer().displayTitle
            let best = messages.first(where: { !$0.text.isEmpty }) ?? messages.first
            return [
                "id": .peerKey(peer.id), "title": .string(title), "participation": .optionalInt(participation),
                "botHasWebApp": botWebApp.map(Value.bool) ?? .null, "addressName": .optionalString(peer.addressName),
                "canViewHistory": .bool(link.canViewHistory), "visible": link.visible.map(Value.bool) ?? .null,
                "members": .optionalInt(data.memberCounts[peer.id]), "preview": best.map {
                    chatListPreviewText(context: context, for: $0, album: messages, renderedPeer: EngineRenderedPeer(peer: peer)).trimmed().loomModel(icons: true)
                } ?? .null,
                "timestamp": .optionalInt(timestamp), "date": .optionalString(date),
                "unread": .optionalInt(preview?.readCounters.count), "markedUnread": preview.map { .bool($0.readCounters.markedUnread) } ?? .null,
                "muted": preview.map { .bool($0.isMuted) } ?? .null,
            ]
        }
        return LoomAppDataUpdate([
            "title": .optionalString(community?.title), "admin": community.map { .bool($0.hasPermission(.manageLinkedPeers)) } ?? .null,
            "collapsed": community?.collapsedInDialogs.map(Value.bool) ?? .null, "pending": .optionalInt(data.cachedData?.pendingRequests),
            "chats": .list(chats),
        ], native: data.peers.values.map { $0._asPeer() })
    }

    private func settings(_ data: CommunityViewSnapshot, _ upload: Value, limit: Int) -> LoomAppDataUpdate {
        let community = data.community
        links = data.cachedData?.linkedPeers.map(\.peerId) ?? []
        return LoomAppDataUpdate([
            "community": community.map { c -> Value in [
                "id": .peerKey(c.id), "title": .string(c.title), "photoCount": .int(c.photo.count),
                "adminRights": .optionalInt(c.adminRights?.rights.rawValue), "isCreator": .bool(c.flags.contains(.isCreator)),
                "banManageLinkedPeers": (c.defaultBannedRights?.flags.contains(.banManageLinkedPeers)).map(Value.bool) ?? .null,
            ] } ?? .null,
            "cached": data.cachedData.map { d -> Value in [
                "adminsCount": .optionalInt(d.adminsCount), "pendingRequests": .optionalInt(d.pendingRequests), "kickedCount": .optionalInt(d.kickedCount),
                "links": .list(d.linkedPeers.compactMap { link in
                    guard let peer = data.peers[link.peerId] else { return nil }
                    return LoomAppDataInviteRecords.peerName(peer, id: peer.id.toInt64(), avatar: peer.id.avatarName, fields: [
                        "visible": link.visible.map(Value.bool) ?? .null, "memberCount": .optionalInt(data.memberCounts[peer.id]),
                    ])
                }),
            ] } ?? .null,
            "upload": upload, "limit": .int(limit), "localizationRevision": .int(ObjectIdentifier(appCurrentLanguage).hashValue),
        ], native: data.peers.values.map { $0._asPeer() } + [community].compactMap { $0 })
    }

    private func save(_ title: String?, _ adminsOnly: Bool?, _ call: LoomCall) {
        let signal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> castError(Void.self) |> mapToSignal { [context, id] peer -> Signal<Never, Void> in
            guard case let .community(community)? = peer else { return .fail(()) }
            let renamed = title.flatMap { $0 == community.title ? nil : context.engine.peers.updatePeerTitle(peerId: id, title: $0) |> ignoreValues |> mapError { _ in } } ?? .complete()
            guard let adminsOnly else { return renamed }
            var flags = community.defaultBannedRights?.flags ?? []
            if adminsOnly { flags.insert(.banManageLinkedPeers) } else { flags.remove(.banManageLinkedPeers) }
            return renamed |> then(context.setDefaultRights(.init(flags: flags, untilDate: community.defaultBannedRights?.untilDate ?? Int32.max), in: id))
        }
        call.onCancel((signal |> deliverOnMainQueue).start(error: { call.fail("failed") }, completed: { call.reply() }).dispose)
    }

    private func pickChat(_ title: String, _ event: String, _ call: LoomCall) {
        let picked = LoomPeerPicker.present(window: context.hostWindow, context: context, title: title, source: .communityChats(excludePeerIds: links), limit: 1)
        picker.set((picked |> take(1) |> deliverOnMainQueue).start(next: { if let id = $0.first { call.send(event, [.peerKey(id)]) } }))
    }

    private static func finish(_ upload: Upload, _ key: String) {
        upload.state.set(.null)
        uploads[key] = nil
    }

    private func pickPhoto(_ event: String, _ call: LoomCall) {
        let context = context, id = id, upload = upload, key = key
        let images = call.ownerScreen.map { screen -> LoomPickedImages in
            if let images = screen.images as? LoomPickedImages { return images }
            let images = LoomPickedImages(fallback: screen.images)
            screen.images = images
            return images
        }
        let failed = { Self.finish(upload, key); call.send(event, []) }
        FeatureFilePanelsHooks.filePanel(with: FeatureFilePanelsHooks.photoExts, allowMultiple: false, canChooseDirectories: false, for: context.window) { paths in
            guard let path = paths?.first else { return }
            let prepared = isolatedImageSignal(URL(fileURLWithPath: path)) |> mapToSignal { image -> Signal<String?, NoError> in
                image.map { (putToTemp(image: $0, compress: true) |> map(Optional.some) |> then(.single(nil))) |> take(1) } ?? .single(nil)
            }
            upload.task.set((prepared |> deliverOnMainQueue).start(next: { path in
                guard let path else { return failed() }
                let url = URL(fileURLWithPath: path)
                isolatedEditorImage(contentsOf: url) { image in
                    guard let image else { removeFile(at: path); return failed() }
                    LoomScreens.open("avatar.editimage", context: context, state: ["avatar": true], native: ["url": url, "image": image], style: .alert, onClose: { removeFile(at: path) }) { result in
                        guard let url = result.fileURL else { return }
                        var picture: String?
                        let clean = { if let picture { images?.remove(picture) }; picture = nil; Self.finish(upload, key) }
                        let sent = isolatedImageSignal(url) |> deliverOnMainQueue |> map { image -> EngineMediaResource in
                            picture = image.flatMap { images?.add($0) }
                            upload.state.set(["progress": 0, "image": .optionalString(picture)])
                            return EngineMediaResource(LocalFileReferenceMediaResource(localFilePath: url.path, randomId: Int64.random(in: .min ... .max)))
                        } |> castError(UploadPeerPhotoError.self) |> mapToSignal { resource in
                            context.engine.peers.updatePeerPhoto(peerId: id, photo: context.engine.peers.uploadedPeerPhoto(resource: resource), mapResourceToAvatarSizes: {
                                mapResourceToAvatarSizes(engine: context.engine, resource: $0, representations: $1)
                            })
                        }
                        Self.uploads[key] = upload
                        upload.task.set((sent |> deliverOnMainQueue).start(next: { if case let .progress(progress) = $0 { upload.state.set(["progress": .double(Double(progress)), "image": .optionalString(picture)]) } else { clean() } },
                                                                          error: { _ in clean(); failed() }, completed: clean))
                    }
                }
            }))
        }
    }
}
