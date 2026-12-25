import ChatPermissions
import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

package final class PollVoterPages {
    package struct Page {
        package var voters: [PollResultsOptionState.Voter] = []
        var count: Int?
        var isLoaded = false
        var isLoading = false
        var canLoadMore = false

        package init(voters: [PollResultsOptionState.Voter] = [], count: Int? = nil, isLoaded: Bool = false, isLoading: Bool = false, canLoadMore: Bool = false) {
            (self.voters, self.count, self.isLoaded, self.isLoading, self.canLoadMore) = (voters, count, isLoaded, isLoading, canLoadMore)
        }
    }

    package typealias Source = (pages: Signal<[Data: Page], NoError>, loadMore: (Data) -> Void)

    private let poll: TelegramMediaPoll, loadMore: (Data) -> Void
    private var pages: [Data: Page] = [:], canCopy = false

    private init(_ poll: TelegramMediaPoll, loadMore: @escaping (Data) -> Void) { (self.poll, self.loadMore) = (poll, loadMore) }

    static func results(_ engine: TelegramEngine) -> (MessageId, TelegramMediaPoll) -> Source {
        { id, poll in
            let results = engine.messages.pollResults(messageId: id, poll: poll)
            return (results.state |> map { state in
                state.options.mapValues { Page(voters: $0.peers, count: $0.count, isLoaded: $0.hasLoadedOnce, isLoading: $0.isLoadingMore, canLoadMore: $0.canLoadMore) }
            }, results.loadMore)
        }
    }

    static func allowsCopying(_ message: Message, peer: Peer?, cachedData: CachedPeerData?) -> Bool {
        peer != nil && !message.isCopyProtected(cachedData: cachedData, peer: peer)
    }

    package static func observe(_ id: MessageId, engine: TelegramEngine, source: ((MessageId, TelegramMediaPoll) -> Source)? = nil, title: @escaping (Peer) -> String, entities: @escaping ([MessageTextEntity]) -> Value,
                                opened: @escaping (PollVoterPages) -> Void, closed: @escaping (PollVoterPages) -> Void) -> Signal<LoomAppDataUpdate, NoError> {
        let source = source ?? results(engine)
        return engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: id)) |> deliverOnMainQueue |> mapToSignal { message -> Signal<LoomAppDataUpdate, NoError> in
            guard let message = message?._asMessage(), let poll = message.media.lazy.compactMap({ $0 as? TelegramMediaPoll }).first else { return .single(LoomAppDataUpdate(.null)) }
            let record = question(poll, entities), (updates, loadMore) = source(id, poll), voters = PollVoterPages(poll, loadMore: loadMore)
            let permission = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.RenderedPeer(id: id.peerId), TelegramEngine.EngineData.Item.Peer.CachedData(id: id.peerId)) |> map { rendered, data in
                let peer = rendered?.peer?._asPeer() ?? message.peers[id.peerId]
                return Self.allowsCopying(message, peer: peer, cachedData: data)
            }
            opened(voters)
            let states: Signal<[Data: Page], NoError> = .single([:]) |> then(updates)
            return combineLatest(states, permission) |> deliverOnMainQueue |> map { pages, allowed in
                (voters.pages, voters.canCopy) = (pages, allowed)
                return voters.update(record, title)
            } |> afterDisposed { Queue.mainQueue().justDispatch { closed(voters) } }
        }
    }

    private static func question(_ poll: TelegramMediaPoll, _ entities: ([MessageTextEntity]) -> Value) -> Value {
        let quiz: Bool
        if case .quiz = poll.kind { quiz = true } else { quiz = false }
        let ballot: [Value] = poll.options.map { option in
            let votes = poll.results.voters?.first { $0.opaqueIdentifier == option.opaqueIdentifier }?.count
            return ["id": .string(option.opaqueIdentifier.base64EncodedString()), "text": .string(option.text), "entities": entities(option.entities), "votes": votes.map { .int(Int($0)) } ?? .null]
        }
        return ["text": .string(poll.text), "entities": entities(poll.textEntities), "options": .list(ballot), "quiz": .bool(quiz), "total": poll.results.totalVoters.map { .int(Int($0)) } ?? .null]
    }

    package func load(_ option: String) {
        guard let id = Data(base64Encoded: option), let page = pages[id], page.canLoadMore, !page.isLoading else { return }
        loadMore(id)
    }

    package func copy(_ field: String, using copyText: (String, [MessageTextEntity]) -> Void) {
        guard canCopy else { return }
        if field == "question" { copyText(poll.text, poll.textEntities) } else if let id = Data(base64Encoded: field), let item = poll.options.first(where: { $0.opaqueIdentifier == id }) {
            copyText(item.text, item.entities)
        }
    }

    private func update(_ question: Value, _ title: (Peer) -> String) -> LoomAppDataUpdate {
        var peers: [Peer] = [], records: [String: Value] = [:]
        for vote in poll.results.voters ?? [] where (vote.count ?? 0) > 0 {
            guard let page = pages[vote.opaqueIdentifier] else { continue }
            let voters = page.voters.compactMap { voter -> Value? in
                guard let raw = voter.peer.peer else { return nil }
                peers.append(raw)
                let peer = EnginePeer(raw)
                return ["id": .peerKey(peer.id), "name": .string(title(raw)), "date": .int(Int(voter.date)), "scam": .bool(peer.isScam), "fake": .bool(peer.isFake),
                        "verified": .bool(peer.isVerified), "premium": .bool(peer.isPremium), "emojiStatus": .bool(peer.emojiStatus != nil), "verificationIcon": .bool(peer.verificationIconFileId != nil)]
            }
            records[vote.opaqueIdentifier.base64EncodedString()] = ["count": page.count.map(Value.int) ?? .null, "loaded": .bool(page.isLoaded), "loading": .bool(page.isLoading), "canLoadMore": .bool(page.canLoadMore), "voters": .list(voters)]
        }
        return LoomAppDataUpdate(["question": question, "canCopy": .bool(canCopy), "pages": .record(LoomRecord(records)), "now": .int(Int(Date().timeIntervalSince1970))], native: peers)
    }
}
