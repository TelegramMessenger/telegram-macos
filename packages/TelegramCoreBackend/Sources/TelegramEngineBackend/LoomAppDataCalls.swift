import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    public enum GroupCallEdit {
        case title(String, Bool), identity(PeerId), comments(Bool), record(Bool, String?, Bool?), mute(Bool), input(String), noise(Bool)
        case captions(Bool), resetLink
    }

    struct ActiveCall {
        let settings: AppValueSignal, captions: AppValueSignal, streamPeer: PeerId?, credentials: Promise<GroupCallStreamCredentials?>, edit: (GroupCallEdit) -> Void
        let end: () -> Signal<Bool, NoError>
    }
    public func activeCall(peerId: PeerId?, creator: Bool, settings: (Signal<Peer?, NoError>, Signal<Peer, NoError>) -> AppValueSignal, captions: AppValueSignal, edit: @escaping (GroupCallEdit) -> Void, end: @escaping () -> Signal<Bool, NoError>) -> (key: String, close: () -> Void) {
        let peer: Signal<Peer?, NoError> = peerId.map { engine.data.subscribe(EngineItem.Peer.Peer(id: $0)) |> map { $0?._asPeer() } } ?? .single(nil)
        let account = engine.data.subscribe(EngineItem.Peer.Peer(id: engine.account.peerId)) |> mapToSignal { peer -> Signal<Peer, NoError> in
                guard let peer else { return .complete() }
                return .single(peer._asPeer())
            }
        let credentials = Promise<GroupCallStreamCredentials?>(nil)
        if creator, let peerId {
            credentials.set(.single(nil) |> then(engine.calls.getGroupCallStreamCredentials(peerId: peerId, isLiveStream: false, revokePreviousCredentials: false)
                |> map(Optional.init) |> `catch` { _ in .single(nil) }))
        }
        return register(\.activeCalls, ActiveCall(settings: settings(peer, account), captions: captions, streamPeer: creator ? peerId : nil, credentials: credentials, edit: edit, end: end))
    }

    struct Room {
        let peer: PeerId?, state: (Int, @escaping (Value) -> Void) -> () -> Void, levels: (@escaping (Value) -> Void) -> () -> Void
        let connection: (@escaping (Value) -> Void) -> () -> Void, perform: (String, [Value]) -> Void, ban: (PeerId, PeerId) -> Void
    }
    public func callRoom(peer: PeerId?, state: @escaping (Int, @escaping (Value) -> Void) -> () -> Void, levels: @escaping (@escaping (Value) -> Void) -> () -> Void,
                         connection: @escaping (@escaping (Value) -> Void) -> () -> Void,
                         perform: @escaping (String, [Value]) -> Void, ban: @escaping (PeerId, PeerId) -> Void) -> (
        String, () -> Void, ([PeerId]) -> Signal<[PeerId: Peer], NoError>, (PeerId) -> Signal<PeerView, NoError>) {
        let (key, close) = register(\.rooms, Room(peer: peer, state: state, levels: levels, connection: connection, perform: perform, ban: ban))
        return (key, close, engine.invitedCallPeers, engine.loomProfileView)
    }
}

private extension TelegramEngine {
    func invitedCallPeers(_ ids: [PeerId]) -> Signal<[PeerId: Peer], NoError> {
        account.postbox.transaction { transaction in ids.reduce(into: [:]) { $0[$1] = transaction.getPeer($1) } }
    }
}
