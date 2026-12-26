import ChatModeTypes
import ChatPermissions
import Foundation
import InputDataUI
import InputView
import LoomCore
import LoomTelegramAPI
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

final class PollVotersPage: LoomBoundLibrary, LoomPageBackend {
    private let context: any AccountContextProtocol, id: MessageId
    private var poll: TelegramMediaPoll?, results: PollResultsContext?, pages: [Data: PollResultsOptionState] = [:], canCopy = false

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.state["peerId"].flatMap(PeerId.init(loomArgument:)),
              let id = arguments.state["messageId"]?.asInt.flatMap(Int32.init(exactly:)) else { return nil }
        (self.context, self.id) = (context, MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id))
    }

    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("page") { self } }

    func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .pollVoters else { return nil }
        return (backend.visible(id.peerId, updates) |> deliverOnMainQueue).start(next: emit).dispose
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case let .loadPollVoters(_, _, option):
            guard let option = Data(base64Encoded: option), let page = pages[option], page.canLoadMore, !page.isLoadingMore else { break }
            results?.loadMore(optionOpaqueIdentifier: option)
        case let .copyPollText(_, _, field):
            guard canCopy, let poll else { break }
            if field == "question" { copyPollText(poll.text, entities: poll.textEntities) }
            else if let option = poll.options.first(where: { $0.opaqueIdentifier == Data(base64Encoded: field) }) { copyPollText(option.text, entities: option.entities) }
        default: return false
        }
        return true
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool { false }

    static func allowsCopying(_ message: Message, peer: Peer?, cachedData: CachedPeerData?) -> Bool {
        peer != nil && !message.isCopyProtected(cachedData: cachedData, peer: peer)
    }

    private var updates: Signal<LoomAppDataUpdate, NoError> {
        let engine = context.engine, id = id
        return engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: id)) |> deliverOnMainQueue |> mapToSignal { [weak self] message -> Signal<LoomAppDataUpdate, NoError> in
            guard let self, let message = message?._asMessage(), let poll = message.media.lazy.compactMap({ $0 as? TelegramMediaPoll }).first else { return .single(LoomAppDataUpdate(.null)) }
            let results = engine.messages.pollResults(messageId: id, poll: poll)
            (self.poll, self.results) = (poll, results)
            let permission = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.RenderedPeer(id: id.peerId), TelegramEngine.EngineData.Item.Peer.CachedData(id: id.peerId)) |> map { rendered, data in
                Self.allowsCopying(message, peer: rendered?.peer?._asPeer() ?? message.peers[id.peerId], cachedData: data)
            }
            return combineLatest(queue: .mainQueue(), .single([:]) |> then(results.state |> map(\.options)), permission) |> map { [weak self] pages, canCopy in
                self?.pages = pages
                self?.canCopy = canCopy
                return Self.record(poll, pages, canCopy: canCopy)
            }
        }
    }

    static func record(_ poll: TelegramMediaPoll, _ pages: [Data: PollResultsOptionState], canCopy: Bool) -> LoomAppDataUpdate {
        let votes = Dictionary((poll.results.voters ?? []).map { ($0.opaqueIdentifier, $0.count) }, uniquingKeysWith: { first, _ in first })
        let options = poll.options.map { option -> Value in
            ["id": .string(option.opaqueIdentifier.base64EncodedString()), "text": .string(option.text), "entities": ChatTextRecords.records(option.entities, associatedMedia: [:]),
             "votes": votes[option.opaqueIdentifier].flatMap { $0 }.map { .int(Int($0)) } ?? .null]
        }
        var peers: [Peer] = [], records: LoomRecord = [:]
        for (option, page) in pages where (votes[option].flatMap { $0 } ?? 0) > 0 {
            let voters = page.peers.compactMap { voter -> Value? in
                guard let raw = voter.peer.peer else { return nil }
                peers.append(raw)
                let peer = EnginePeer(raw)
                return ["id": .string(String(peer.id.toInt64())), "name": .string(raw.displayTitle), "date": .int(Int(voter.date)), "scam": .bool(peer.isScam), "fake": .bool(peer.isFake),
                        "verified": .bool(peer.isVerified), "premium": .bool(peer.isPremium), "emojiStatus": .bool(peer.emojiStatus != nil), "verificationIcon": .bool(peer.verificationIconFileId != nil)]
            }
            records[option.base64EncodedString()] = ["count": page.count.map(Value.int) ?? .null, "loaded": .bool(page.hasLoadedOnce), "loading": .bool(page.isLoadingMore), "canLoadMore": .bool(page.canLoadMore), "voters": .list(voters)]
        }
        let question: Value = ["text": .string(poll.text), "entities": ChatTextRecords.records(poll.textEntities, associatedMedia: [:]), "options": .list(options),
                               "quiz": .bool(poll.isQuiz), "total": poll.results.totalVoters.map { .int(Int($0)) } ?? .null]
        return LoomAppDataUpdate(["question": question, "canCopy": .bool(canCopy), "pages": .record(records), "now": .int(Int(Date().timeIntervalSince1970))], native: peers)
    }
}
