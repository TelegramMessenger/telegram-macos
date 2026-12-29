import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    public func refreshedCloseFriends() -> Signal<[EnginePeer.Id], UpdatedRemotePeerError> {
        let friends = TelegramEngine.EngineData.Item.Contacts.CloseFriends()
        return data.get(friends) |> castError(UpdatedRemotePeerError.self) |> mapToSignal { [peers, data] current -> Signal<[EnginePeer.Id], UpdatedRemotePeerError> in
            let references = current.compactMap { PeerReference($0._asPeer()) }
            guard references.count == current.count else { return .fail(.generic) }
            return combineLatest(references.map { peers.updatedRemotePeer(peer: $0) })
            |> mapToSignal { _ in data.get(friends) |> castError(UpdatedRemotePeerError.self) |> map { $0.map(\.id) } }
        }
    }
}

extension LoomAppDataAccountBackend {
    struct StoryEditor { let state: (@escaping (Value) -> Void) -> () -> Void, peers: ([Peer]) -> Void }
    public func storyEditor(state: @escaping (@escaping (Value) -> Void) -> () -> Void, peers: @escaping ([Peer]) -> Void) -> (String, () -> Void) {
        return register(\.storyEditors, StoryEditor(state: state, peers: peers))
    }
    func storyMentions(_ editor: StoryEditor, query: String?) -> AppDataSignal {
        guard let query else { return .single(.emptyUpdate) }
        let source: Signal<[Peer], NoError>
        if query.isEmpty {
            source = engine.peers.recentPeers() |> map { recent in
                guard case let .peers(peers) = recent else { return [] }
                return peers
            }
        } else { source = engine.contacts.searchTypedPeers(query) |> map { $0.compactMap { $0.peer?._asPeer() } } }
        return combineLatest(source, hooks.visibility) |> deliverOnMainQueue |> map { peers, visibility in
            let visible = peers.filter { visibility.isVisible($0.id) }
            editor.peers(visible)
            let rows: [Value] = visible.map { ["id": .peerKey($0.id), "username": .string($0.addressName ?? ""), "user": .bool($0 is TelegramUser)] }
            return LoomAppDataUpdate(["query": .string(query), "peers": .list(rows)], native: visible)
        }
    }
    public func resolveStory(_ id: StoryId) -> Signal<StoryId?, NoError> {
        engine.storedStoryId(id) |> mapToSignal { [engine] existing in
            if let existing { return .single(existing) }
            return engine.messages.refreshStories(peerId: id.peerId, ids: [id.id]) |> map { _ -> StoryId? in } |> then(engine.storedStoryId(id))
        }
    }
    public typealias StoryPlayback = (
        key: String, close: () -> Void, viewers: (PeerId, EngineStoryItem) -> EngineStoryViewListContext,
        message: (MessageId) -> Signal<Bool, GetMessagesError>, peer: (PeerId) -> Signal<(EnginePeer, String), NoError>,
        link: (PeerId, Int32) -> Signal<String?, NoError>, delete: (PeerId, Int32) -> Signal<Never, DeleteStoriesError>,
        pin: (PeerId, EngineStoryItem) -> Signal<Never, UpdateStoriesArePinnedError>, react: (PeerId, EngineStoryItem, MessageReaction.Reaction?) -> Void,
        stealth: () -> Void, archive: (PeerId, Bool) -> Void, opened: (MessageId) -> Void)
    public func storyViewer(state: @escaping (@escaping (Value) -> Void) -> () -> Void, dispatch: @escaping (String, String) -> Void) -> StoryPlayback {
        let session = LiveSession(state: state, dispatch: dispatch)
        let (key, close) = register(\.openStories, session), engine = engine
        return (key, close, { peerId, story in
            let views = story.views ?? .init(seenCount: 0, reactedCount: 0, forwardCount: 0, seenPeers: [], reactions: [], hasList: false)
            let list = engine.messages.storyViewList(peerId: peerId, id: story.id, views: views, listMode: .everyone, sortMode: peerId.namespace == Namespaces.Peer.CloudChannel ? .repostsFirst : .reactionsFirst)
            list.loadMore()
            return list
        }, { id in
            session.run(.viewerMessage, engine.messages.getMessagesLoadIfNecessary([id]) |> mapToSignal { result -> Signal<Bool, GetMessagesError> in
                if case let .result(messages) = result { return .single(!messages.isEmpty) }
                return .never()
            })
        }, { id in
            session.run(.viewerPeer, engine.data.subscribe(EngineItem.Peer.Peer(id: id), EngineItem.Peer.AboutText(id: id))
            |> take(1) |> mapToSignal { peer, about -> Signal<(EnginePeer, String), NoError> in
                guard let peer else { return .complete() }
                if case let .known(text) = about { return .single((peer, text ?? "")) }
                return .single((peer, ""))
            })
        }, { session.run(.viewerLink, engine.messages.exportStoryLink(peerId: $0, id: $1)) },
        { session.run(.viewerDelete, engine.messages.deleteStories(peerId: $0, ids: [$1])) },
        { session.run(.viewerPin, engine.messages.updateStoriesArePinned(peerId: $0, ids: [$1.id: $1], isPinned: !$1.isPinned)) }, { id, story, reaction in
            session.send(.viewerReact) { _ = engine.messages.setStoryReaction(peerId: id, id: story.id, reaction: reaction, previousReaction: story.myReaction).start() }
        }, { session.send(.viewerStealth) { _ = engine.messages.enableStoryStealthMode().start() } },
        { id, hidden in session.send(.viewerArchive) { engine.peers.updatePeerStoriesHidden(id: id, isHidden: hidden) } },
        { id in session.send(.viewerOpenPost) { engine.feed.reportEvent(peerId: id.peerId, messageId: id.id, action: .openPost, surface: .story) } })
    }
}
