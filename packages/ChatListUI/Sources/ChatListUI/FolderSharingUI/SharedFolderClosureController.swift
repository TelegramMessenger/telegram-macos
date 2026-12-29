import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public final class SharedFolderBinding: LoomBoundLibrary, LoomAppDataHost {
    public let content: JoinCloudFolderMode
    public let peers: [EnginePeer.Id]
    public let changes: ValuePromise<[ExportedChatFolderLink]>
    private let environment: FolderSharingUIEnvironment
    private var links: [ExportedChatFolderLink] {
        didSet { changes.set(links) }
    }

    private let context: any AccountContextProtocol

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let content: JoinCloudFolderMode = arguments.native("content"),
              let environment = arguments.native("environment") ?? (context as? FolderSharingUIEnvironment) else { return nil }
        (self.context, self.content, self.environment) = (context, content, environment)
        peers = content.peers.map(\.id)
        links = content.inviteLinks ?? []
        changes = ValuePromise(links, ignoreRepeated: true)
    }

    public func link(_ id: String) -> ExportedChatFolderLink? {
        links.first { $0.slug == id }
    }

    public func change(_ old: String?, _ replacement: ExportedChatFolderLink?) {
        if let old, let index = links.firstIndex(where: { $0.slug == old }) {
            links.replaceSubrange(index...index, with: [replacement].compactMap { $0 })
        } else if old == nil, let replacement {
            links.append(replacement)
        }
    }

    public func limits(_ deleting: [String]) -> Signal<(limitFilters: Bool, limitInvites: Bool), NoError> {
        guard case let .sharedLinks(filter, _) = content else { return .never() }
        return environment.sharingLimits(current: filter, links: links.filter { !deleting.contains($0.slug) })
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        avatars.update(content.peers)
        screen.images = avatars
        let mode: String
        var filter: ChatListFilter?, updatesFolderId: Int32?
        switch content {
        case .join: mode = "join"
        case let .joinChats(updates, _, value): mode = "updates"; filter = value; updatesFolderId = updates.folderId
        case let .remove(value, _, _): mode = "remove"; filter = value
        case let .sharedLinks(value, _): mode = "links"; filter = value
        }
        let joined = content.alreadyMemberPeerIds
        screen.state["folder"] = [
            "mode": .string(mode), "name": filter != nil && filter?.data == nil ? .null : .string(content.title),
            "localFilterId": content.localFilterId.map { .int(Int($0)) } ?? .null,
            "updatesFolderId": updatesFolderId.map { .int(Int($0)) } ?? .null,
            "hasSharedLinks": .bool(filter?.data?.hasSharedLinks == true),
            "defaultSelection": content.initialSelection.map { .list($0.map { .string(String($0.toInt64())) }) } ?? .null,
            "nameEmoji": .list(content.titleEntities.compactMap { entity -> Value? in
                guard case let .CustomEmoji(_, fileId) = entity.type else { return nil }
                return ["offset": .int(entity.range.lowerBound), "length": .int(entity.range.count), "emoji": .string(String(fileId))]
            }),
            "peers": .list(content.peers.map { $0._asPeer() }.map { peer in
                ["id": .string(String(peer.id.toInt64())), "title": .string(peer.displayTitle),
                 "joined": .bool(joined.contains(peer.id)), "isChannel": .bool(peer.isChannel), "isForum": .bool(peer.isForum)]
            })
        ]
    }

    public func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        switch request.fields {
        case .invitations:
            return changes.get().start(next: { links in
                update(.list(links.map { link in
                    ["id": .string(link.slug), "title": .string(link.title), "url": .string(link.link), "peerCount": .int(link.peerIds.count), "revoked": .bool(link.isRevoked)]
                }))
            }).dispose
        case .folderCounts:
            let items = peers.map { TelegramEngine.EngineData.Item.Peer.ParticipantCount(id: $0) }
            return (context.engine.data.get(EngineDataMap(items)) |> deliverOnMainQueue).start(next: { counts in
                var result: [String: Value] = [:]
                for (id, count) in counts { result[String(id.toInt64())] = count.map(Value.int) }
                update(.record(LoomRecord(result)))
            }).dispose
        default: return {}
        }
    }

    public func perform(_ request: LoomActionRequest, call _: LoomCall) {
        guard case let .leaveFolder(ids) = request.fields, case let .remove(filter, _, _) = content else { return }
        let selected = Set(ids.compactMap(EnginePeer.Id.init(loomArgument:)))
        _ = context.engine.peers.leaveChatFolder(folderId: filter.id, removePeerIds: peers.filter(selected.contains)).startStandalone()
    }

    public func write(_ request: LoomWriteRequest, call: LoomCall) {
        switch request.fields {
        case let .joinFolderInvite(ids): joinFolder(ids, call)
        case let .exportLink(deleting): exportFolderLink(deleting, call)
        case let .removeLink(slug):
            guard case let .sharedLinks(filter, _) = content, case let .filter(id, _, _, _) = filter, let link = link(slug) else { return call.fail("generic") }
            call.complete(context.engine.peers.deleteChatFolderLink(filterId: id, link: link) |> map { _ -> Void in } |> then(.single(())), value: { [weak self] _ in
                self?.change(link.slug, nil)
                return .null
            }, error: { _ in "generic" })
        default: call.fail("generic")
        }
    }

    private func joinFolder(_ inputIds: [Value], _ call: LoomCall) {
        let selected = Set(inputIds.compactMap(EnginePeer.Id.init(loomArgument:))), ids = peers.filter(selected.contains)
        func failure(_ error: JoinChatFolderLinkError) -> Value {
            switch error {
            case .dialogFilterLimitExceeded: return "folders"
            case .sharedFolderLimitExceeded: return "sharedFolders"
            case .tooManyChannels: return "inactiveChannels"
            case .tooManyChannelsInAccount: return "channels"
            case .generic: return "generic"
            }
        }
        switch content {
        case let .join(slug, _):
            call.complete(context.engine.peers.joinChatFolderLink(slug: slug, peerIds: ids), value: {
                ["folderId": .int(Int($0.folderId)), "name": .string($0.title.text), "joinedCount": .int($0.newChatCount)]
            }, error: failure)
        case let .joinChats(updates, _, filter):
            let name: Value = if case let .filter(_, title, _, _) = filter { .string(title.text) } else { .null }
            call.complete(context.engine.peers.joinAvailableChatsInFolder(updates: updates, peerIds: ids) |> map { _ -> Void in } |> then(.single(())), value: { _ in
                ["folderId": .null, "name": name, "joinedCount": .int(ids.count)]
            }, error: failure)
        case .remove, .sharedLinks:
            call.fail("generic")
        }
    }

    private func exportFolderLink(_ deleting: [Value], _ call: LoomCall) {
        guard case let .sharedLinks(filter, _) = content, case let .filter(id, _, _, data) = filter else { return call.fail("generic") }
        let ids = data.includePeers.peers, engine = context.engine
        let loaded = engine.data.get(EngineDataList(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
        let request = combineLatest(loaded, limits(deleting.compactMap(\.asString))) |> take(1) |> deliverOnMainQueue |> castError(String.self)
        |> mapToSignal { peers, limits -> Signal<ExportedChatFolderLink?, String> in
            guard peers.contains(where: { $0.map { peerCanBeSharedInFolder($0._asPeer()) } == true }) else { return .single(nil) }
            if limits.limitFilters { return .fail("sharedFolders") }
            if limits.limitInvites { return .fail("sharedInvites") }
            return engine.peers.exportChatFolder(filterId: id, title: "", peerIds: ids) |> map { Optional($0) } |> mapError {
                switch $0 {
                case .limitExceeded: return "sharedInvites"
                case .sharedFolderLimitExceeded: return "sharedFolders"
                case .tooManyChannels: return "inactiveChannels"
                case .tooManyChannelsInAccount: return "channels"
                case .someUserTooManyChannels: return "someUserTooManyChannels"
                case .generic: return "generic"
                }
            }
        }
        call.complete(request, value: { [weak self] link in
            guard let link else { return .null }
            self?.change(nil, link)
            return .string(link.slug)
        }, error: Value.string)
    }

    public func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [weak self] value in
            guard let self, let args = value.asList, args.count == 2 else { return }
            switch args[0].text {
            case "navigate":
                if let id = args[1].asInt.flatMap(Int32.init(exactly:)) { environment.navigateToFilter(id) }
            case "limit":
                switch args[1].text {
                case "folders": AppActions.perform(.featureShowPremiumLimit, context, (.folders, nil))
                case "sharedFolders": AppActions.perform(.featureShowPremiumLimit, context, (.sharedFolders, nil))
                case "sharedInvites": AppActions.perform(.featureShowPremiumLimit, context, (.sharedInvites, nil))
                case "channels": AppActions.perform(.featureShowPremiumLimit, context, (.channels, nil))
                case "inactiveChannels": AppActions.perform(.featureShowInactiveChannels, context, (.join, nil))
                default: break
                }
            case "open":
                guard case let .sharedLinks(filter, _) = content, filter.data != nil else { return }
                let link = self.link(args[1].text)
                guard args[1] == .null || link != nil else { return }
                LoomScreens.present("folder.sharelink", context: context, native: ["filter": filter, "link": link as Any, "updated": { [weak self] (old: ExportedChatFolderLink, new: ExportedChatFolderLink?) in
                    self?.change(old.slug, new)
                }])
            default: break
            }
        }
    }
}
