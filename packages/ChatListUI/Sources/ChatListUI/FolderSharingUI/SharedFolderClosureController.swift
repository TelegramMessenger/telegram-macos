import FeatureNavigation
import Foundation
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public final class SharedFolderBinding {
    public var managesLinks: Bool { content.inviteLinks != nil }
    public let content: JoinCloudFolderMode
    public let peers: [PeerId]
    public let changes: ValuePromise<[ExportedChatFolderLink]>
    private let environment: FolderSharingUIEnvironment
    private var links: [ExportedChatFolderLink] {
        didSet { changes.set(links) }
    }

    init(_ content: JoinCloudFolderMode, environment: FolderSharingUIEnvironment) {
        self.content = content
        self.environment = environment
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
}

func sharedFolder(_ args: LoomScreenArguments) -> LoomScreenConfiguration? {
    guard let context = args.context, let host = context as? LoomUIContextProviding, let content: JoinCloudFolderMode = args.native("content"),
          let environment = args.native("environment") ?? (context as? FolderSharingUIEnvironment) else { return nil }
    let binding = SharedFolderBinding(content, environment: environment)
    let avatars = FeaturePeerAvatars.make(account: context.account, fallback: host.loomImages)
    avatars.update(content.peers)
    let mode: String
    var filter: ChatListFilter?
    switch content {
    case .join: mode = "join"
    case .joinChats: mode = "updates"
    case let .remove(value, _, _): mode = "remove"; filter = value
    case let .sharedLinks(value, _): mode = "links"; filter = value
    }
    let joined = content.alreadyMemberPeerIds
    let data: Value = [
        "mode": .string(mode), "name": filter != nil && filter?.data == nil ? .null : .string(content.title),
        "localFilterId": content.localFilterId.map { .int(Int($0)) } ?? .null,
        "hasSharedLinks": .bool(filter?.data?.hasSharedLinks == true),
        "defaultSelection": content.initialSelection.map { .list($0.map { .string(String($0.toInt64())) }) } ?? .null,
        "nameEmoji": .list(content.titleEntities.compactMap { entity -> Value? in
            guard case let .CustomEmoji(_, fileId) = entity.type else { return nil }
            return ["offset": .int(entity.range.lowerBound), "length": .int(entity.range.count), "emoji": .string(String(fileId))]
        }),
        "peers": .list(content.peers.map { peer in
            ["id": .string(String(peer.id.toInt64())), "title": .string(FeaturePeerAvatars.peerDisplayTitle(peer)),
             "joined": .bool(joined.contains(peer.id)), "isChannel": .bool(peer.isChannel), "isForum": .bool(peer.isForum)]
        })
    ]
    let meta: [String: Value] = mode == "links" ? ["button": .null, "analytics": "settings.folders.sharing.links"] : [:]
    return LoomScreenConfiguration(state: ["folder": data], images: avatars, meta: meta, configure: { controller in
        guard let modal = controller as? LoomScreenModal else { return }
        _ = modal.screen.hostObject("sharedFolder") { binding }
        modal.screen.onPublish = { value in
            guard let args = value.asList, args.count == 2 else { return }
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
                let link = binding.link(args[1].text)
                guard args[1] == .null || link != nil else { return }
                LoomScreens.present("folder.sharelink", context: context, native: ["filter": filter, "link": link as Any, "updated": { [weak binding] (old: ExportedChatFolderLink, new: ExportedChatFolderLink?) in
                    binding?.change(old.slug, new)
                }])
            default: break
            }
        }
    })
}
