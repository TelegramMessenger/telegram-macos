import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

public final class LoomMediaHistoryBackend: LoomAppDataBackend {
    public let hub = LoomAppDataHub()
    private let read: LoomAppDataRead, observe: (@escaping (Value) -> Void) -> () -> Void
    private let dispatch: (LoomActionRequest, LoomCall) -> Void
    init(saved: Bool, observe: @escaping (@escaping (Value) -> Void) -> () -> Void, dispatch: @escaping (LoomActionRequest, LoomCall) -> Void) {
        read = saved ? .mediaSavedMessages : .mediaPolls
        (self.observe, self.dispatch) = (observe, dispatch)
    }
    public func start(_ requestRead: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let read = requestRead.operation
        guard read == self.read else { emit(.init(.null)); return {} }
        return observe { emit(.init($0)) }
    }
    public func perform(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard requestAction.operation.rawValue.hasPrefix(read == .mediaSavedMessages ? "peerMediaSavedMessages." : "peerMediaPolls.") else { return }
        dispatch(requestAction, call)
    }
    public func present(_ native: Any, for call: LoomCall) {}
    public func setting(_ key: String) -> LoomAppSetting? { nil }
}

extension LoomAppDataAccountBackend {
    public func mediaHistory(peerId: PeerId, saved: Bool, observe: @escaping (@escaping (Value) -> Void) -> () -> Void,
                             page: @escaping (String) -> Void, vote: @escaping (Int, [Data], Bool, LoomCall) -> Void,
                             close: @escaping (Int) -> Void, reveal: @escaping (Int, String?) -> Void, search: @escaping (String) -> Void) -> (AnyObject, (
            peer: Signal<EnginePeer?, NoError>, wallpaper: Signal<TelegramWallpaper?, NoError>, refreshTags: Signal<Never, NoError>,
            search: (String) -> Signal<[Message], NoError>, vote: (MessageId, [Data]) -> Signal<TelegramMediaPoll?, RequestMessageSelectPollOptionError>,
            message: (MessageId) -> Signal<EngineMessage?, NoError>, close: (MessageId) -> Signal<Void, NoError>)) {
        let backend = LoomMediaHistoryBackend(saved: saved, observe: observe) { request, call in
            switch request.fields {
            case .pollsPage(let direction), .savedPage(let direction): page(direction)
            case .savedSearch(let query): search(query)
            case .pollsClose(let row), .savedClose(let row): close(row)
            case .pollsReveal(let row): reveal(row, nil)
            case .savedReveal(let row, let message): reveal(row, message)
            case .pollsVote(let row, let items, let submit), .savedVote(let row, let items, let submit):
                if let options = LoomAppData.pollOptions(.list(items)) { vote(row, options, submit, call) }
            default: break
            }
        }
        let engine = engine
        return (backend, (engine.data.subscribe(EngineItem.Peer.Peer(id: peerId)), engine.data.subscribe(EngineItem.Peer.Wallpaper(id: peerId)),
            engine.stickers.refreshSavedMessageTags(subPeerId: peerId), { query in
                let location: SearchMessagesLocation = .peer(peerId: engine.account.peerId, fromId: nil, tags: nil, reactions: nil, threadId: peerId.toInt64(), minDate: nil, maxDate: nil)
                return engine.messages.searchMessages(location: location, query: query, state: nil) |> map { $0.0.messages }
            }, { engine.messages.requestMessageSelectPollOption(messageId: $0, opaqueIdentifiers: $1) }, { engine.data.get(EngineItem.Messages.Message(id: $0)) },
            { engine.messages.requestClosePoll(messageId: $0) }))
    }
}
