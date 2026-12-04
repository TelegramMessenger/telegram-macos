import Cocoa
import FoundationUtils
import DateUtils
import InputDataUI
import InputView
import LoomCore
import LoomTelegram
import LoomUI
import MessageTextUtils
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import TGUIKit

public enum CommunityViewLoomLibrary {
    public struct Preview {
        public let messages: [Message]
        public let readCounters: EnginePeerReadCounters

        public init(messages: [Message], readCounters: EnginePeerReadCounters) {
            self.messages = messages
            self.readCounters = readCounters
        }
    }

    public struct Snapshot {
        public let community: TelegramCommunity?
        public let cachedData: CachedCommunityData?
        public let peers: [PeerId: EnginePeer]
        public let memberCounts: [PeerId: Int32]
        public let previews: [PeerId: Preview]
    }

    private final class Store {
        var snapshot: Snapshot?
        var requests = DisposableSet()

        deinit {
            requests.dispose()
        }
    }

    static func make(context: any AccountContextProtocol, communityId: PeerId) -> (libraries: LoomLibraries, images: LoomImageSource) {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let store = Store()
        let avatars = avatarSource(context: context)

        libraries.implementSource("community.viewState") { _, _, update in
            store.requests.dispose()
            let requests = DisposableSet()
            store.requests = requests
            let subscription = (snapshot(context: context, communityId: communityId)
                |> deliverOnPrepareQueue
                |> map { ($0, value($0, context: context)) }
                |> deliverOnMainQueue).start(next: { snapshot, value in
                    store.snapshot = snapshot
                    avatars.update(snapshot.peers.values.map { $0._asPeer() })
                    update(value)
                })
            return {
                subscription.dispose()
                requests.dispose()
                store.snapshot = nil
            }
        }
        libraries.implementAction("community.setViewCollapsed") { args, call in
            guard case let .bool(collapsed)? = args.first else { return }
            store.requests.add((context.engine.peers.toggleCommunityCollapsedInDialogs(communityId: communityId, collapsed: collapsed)
                |> deliverOnMainQueue).start(error: { _ in call.send("communityViewFailed", []) }))
        }
        libraries.implementAction("community.toggleViewMute") { args, _ in
            guard let id = args.first.flatMap(peerId) else { return }
            store.requests.add(context.engine.peers.togglePeerMuted(peerId: id, threadId: nil).startStandalone())
        }
        libraries.implementAction("community.changeViewLink") { args, call in
            guard let id = args.first.flatMap(peerId), args.count == 2 else { return }
            store.requests.add((context.engine.peers.toggleCommunityPeerLink(communityId: communityId, peerId: id,
                                                                            action: args[1] == .null ? .unlink : .link(visible: args[1].isTruthy))
                |> deliverOnMainQueue).start(error: { _ in call.send("communityViewFailed", []) }))
        }
        libraries.implementAction("community.openViewEdit") { _, _ in
            LoomScreens.open("community.edit", context: context, native: ["communityId": communityId], presentation: .push)
        }
        libraries.implementAction("community.openMiniApp") { args, _ in
            guard let id = args.first.flatMap(peerId) else { return }
            _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> deliverOnMainQueue).start(next: { peer in
                if let peer, botHasWebApp(peer) == true {
                    AppActions.perform(.communityOpenMainApp, context, peer)
                }
            })
        }
        libraries.implementAction("community.openViewRequests") { _, call in
            LoomScreens.open("community.requests", context: context, native: ["communityId": communityId], presentation: .modal, onResult: { result in
                if result.asString == "settings" {
                    call.send("communityViewRequestSettings", [])
                }
            })
        }
        libraries.implementAction("community.pickViewChat") { args, call in
            guard let title = args.first?.text else { return }
            let excluded = store.snapshot?.cachedData?.linkedPeers.map(\.peerId) ?? []
            store.requests.add(((AppActions.perform(.communitySelectChatToAdd, context, (title, excluded)) ?? .single([]))
                |> take(1)
                |> deliverOnMainQueue).start(next: { ids in
                    if let id = ids.first {
                        call.send("communityViewChatPicked", [.string(String(id.toInt64()))])
                    }
                }))
        }
        libraries.implementAction("community.openViewAddChat") { args, _ in
            guard let id = args.first.flatMap(peerId) else { return }
            LoomScreens.open("community.add", context: context, state: ["communityId": .string(String(communityId.toInt64())), "peerId": .string(String(id.toInt64()))], presentation: .modal, onResult: { _ in
                context.account.viewTracker.forceUpdateCachedPeerData(peerId: communityId)
            })
        }
        return (libraries, avatars)
    }

    static func avatarSource(context: any AccountContextProtocol) -> LoomPeerAvatars {
        LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages) { size in
            .avatar(size.width == 44 ? 20 : .text)
        }
    }

    private static func peerId(_ value: Value) -> PeerId? {
        Int64(value.text).map { PeerId($0) }
    }

    static func botHasWebApp(_ peer: EnginePeer) -> Bool? {
        guard case let .user(user) = peer else { return nil }
        return user.botInfo?.flags.contains(.hasWebApp)
    }

    static func canAddChats(_ community: TelegramCommunity?) -> Bool {
        guard let community else { return false }
        return community.hasPermission(.manageLinkedPeers) || community.defaultBannedRights?.flags.contains(.banManageLinkedPeers) != true
    }

    public static func snapshot(context: any AccountContextProtocol, communityId: PeerId, refresh: Bool = true) -> Signal<Snapshot, NoError> {
        let communityPeer = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: communityId))
        let cachedData = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: communityId))
            |> map { $0 as? CachedCommunityData }
        let ids = cachedData
            |> map { $0?.linkedPeers.map(\.peerId) ?? [] }
            |> distinctUntilChanged
        let linkedData = ids |> mapToSignal { ids -> Signal<([PeerId: EnginePeer], [PeerId: Int32], [PeerId: Preview]), NoError> in
            guard !ids.isEmpty else { return .single(([:], [:], [:])) }
            if refresh {
                for id in ids { context.account.viewTracker.forceUpdateCachedPeerData(peerId: id) }
            }
            return combineLatest(
                context.engine.data.subscribe(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) })),
                context.engine.data.subscribe(EngineDataMap(ids.map { TelegramEngine.EngineData.Item.Peer.CachedData(id: $0) })),
                combineLatest(ids.map { preview(context: context, peerId: $0) })
            ) |> map { peers, peerData, previews in
                var peerMap: [PeerId: EnginePeer] = [:]
                var counts: [PeerId: Int32] = [:]
                for id in ids {
                    peerMap[id] = peers[id] ?? nil
                    if let channel = (peerData[id] ?? nil) as? CachedChannelData {
                        counts[id] = channel.participantsSummary.memberCount
                    } else if let group = (peerData[id] ?? nil) as? CachedGroupData, let participants = group.participants {
                        counts[id] = Int32(participants.participants.count)
                    }
                }
                return (peerMap, counts, Dictionary(zip(ids, previews), uniquingKeysWith: { first, _ in first }))
            }
        }
        if refresh {
            context.account.viewTracker.forceUpdateCachedPeerData(peerId: communityId)
        }
        return combineLatest(communityPeer, cachedData, linkedData)
            |> map { peer, data, linked in
                let community: TelegramCommunity?
                if case let .community(value) = peer { community = value } else { community = nil }
                return Snapshot(community: community, cachedData: data, peers: linked.0, memberCounts: linked.1, previews: linked.2)
            }
    }

    private static func preview(context: any AccountContextProtocol, peerId: PeerId) -> Signal<Preview, NoError> {
        let ignored = Set(Namespaces.Message.allNonRegular).union(Namespaces.Message.allEphemeral)
        return combineLatest(
            context.account.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 10, clipHoles: false, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: Set(), tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .not(ignored), orderStatistics: []),
            context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.PeerReadCounters(id: peerId))
        ) |> map { viewData, counters in
            let (view, _, _) = viewData
            guard let last = view.entries.last?.message else { return Preview(messages: [], readCounters: counters) }
            let messages = last.groupingKey.map { key in view.entries.map(\.message).filter { $0.groupingKey == key } } ?? [last]
            return Preview(messages: messages, readCounters: counters)
        }
    }

    static func value(_ snapshot: Snapshot, context: any AccountContextProtocol) -> Value {
        let chats = (snapshot.cachedData?.linkedPeers ?? []).map { link -> Value in
            guard let peer = snapshot.peers[link.peerId] else { return .null }
            let preview = snapshot.previews[link.peerId]
            let messages = preview?.messages ?? []
            let timestamp = messages.first?.timestamp
            let date = timestamp.flatMap { DateUtils.string(forMessageListDate: Int32(clamping: Int64(Double($0) - context.timeDifference))) }
            let participation: Value
            if case let .channel(channel) = peer {
                participation = .int(Int(channel.participationStatus.rawValue))
            } else {
                participation = .null
            }
            let fields: [String: Value] = [
                "id": .string(String(peer.id.toInt64())),
                "title": .string(peer._asPeer().displayTitle),
                "participation": participation,
                "botHasWebApp": botHasWebApp(peer).map(Value.bool) ?? .null,
                "addressName": peer.addressName.map(Value.string) ?? .null,
                "canViewHistory": .bool(link.canViewHistory),
                "visible": link.visible.map(Value.bool) ?? .null,
                "members": snapshot.memberCounts[peer.id].map { .int(Int($0)) } ?? .null,
                "preview": previewSpans(messages, peer: peer, context: context),
                "timestamp": timestamp.map { .int(Int($0)) } ?? .null,
                "date": date.map(Value.string) ?? .null,
                "unread": preview.map { .int(Int($0.readCounters.count)) } ?? .null,
                "markedUnread": preview.map { .bool($0.readCounters.markedUnread) } ?? .null,
                "muted": preview.map { .bool($0.readCounters.isMuted) } ?? .null,
            ]
            return .record(fields)
        }
        return .record([
            "title": snapshot.community.map { .string($0.title) } ?? .null,
            "admin": snapshot.community.map { .bool($0.hasPermission(.manageLinkedPeers)) } ?? .null,
            "collapsed": (snapshot.community?.collapsedInDialogs).map(Value.bool) ?? .null,
            "pending": snapshot.cachedData?.pendingRequests.map { .int(Int($0)) } ?? .null,
            "chats": .list(chats),
        ])
    }

    private static func previewSpans(_ messages: [Message], peer: EnginePeer, context: any AccountContextProtocol) -> Value {
        guard let message = messages.first(where: { !$0.text.isEmpty }) ?? messages.first else { return .list([]) }
        let preview = chatListText(account: context.account, for: message, messagesCount: messages.count,
                                   renderedPeer: EngineRenderedPeer(peer: peer), isPremium: context.isPremium).trimmed
        let string = preview.string as NSString
        var spans: [Value] = []
        preview.enumerateAttributes(in: NSRange(location: 0, length: string.length)) { attributes, range, _ in
            let font = attributes[.font] as? NSFont
            let traits = font?.fontDescriptor.symbolicTraits ?? []
            let emoji = (attributes[TextInputAttributes.embedded] as? EmbeddedCustomEmojiAttributeValue)?.customEmojiAttribute
            let stars = (emoji?.file?.resource as? LocalBundleResource)?.name == XTR_ICON
            spans.append(.record([
                "text": .string(emoji?.emoji ?? string.substring(with: range)),
                "emoji": stars ? .null : emoji.map { .string(String($0.fileId)) } ?? .null,
                "image": stars ? .string("icon.communityPreviewStars") : .null,
                "italic": .bool(traits.contains(.italic)),
                "weight": traits.contains(.bold) ? .string("bold") : .null,
                "mono": .bool(font?.isFixedPitch == true),
                "strike": .bool((attributes[.strikethroughStyle] as? NSNumber)?.boolValue == true),
            ]))
        }
        return .list(spans)
    }
}

public func showCommunityView(_ context: any AccountContextProtocol, communityId: PeerId) {
    _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: communityId)) |> deliverOnMainQueue).start(next: { peer in
        let community: TelegramCommunity?
        if case let .community(value) = peer { community = value } else { community = nil }
        let canAddChats = CommunityViewLoomLibrary.canAddChats(community)
        if let modal = CommunityViewController(context, communityId: communityId, canAddChats: canAddChats, title: community?.title) {
            showModal(with: modal, for: context.window)
        }
    })
}
