import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend

final class BlockedPeople: LoomAppDataHost, LoomBoundLibrary {
    private let context: any AccountContextProtocol

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
    }

    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("blockedPeople") { self } }

    func observe(_: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        combineLatest(queue: .mainQueue(), context.blockedPeersContext.state, HiddenChatsContext.context(for: context.account).visibility).start(next: { [account = context.account] state, visibility in
            let peers = state.peers.compactMap { visibility.isVisible($0.peerId) ? $0.peer : nil }
            LoomPeerAvatars.source(call, account: account)?.update(peers)
            update(["loading": .bool(state.isLoadingMore), "canLoadMore": .bool(state.canLoadMore), "total": state.totalCount.map { .int($0 - state.peers.count + peers.count) } ?? .null, "ids": .list(peers.map { .string(String($0.id.toInt64())) }),
                "peers": .list(peers.map { LoomAppDataInviteRecords.peerName(EnginePeer($0), id: $0.id.toInt64(), avatar: LoomPeerAvatars.name($0.id)) })])
        }).dispose
    }

    func perform(_: LoomActionRequest, call _: LoomCall) { context.blockedPeersContext.loadMore() }

    func write(_ request: LoomWriteRequest, call: LoomCall) {
        let blocked = context.blockedPeersContext
        switch request.fields {
        case let .block(key): if let id = Int64(key) { return call.complete(blocked.add(peerId: EnginePeer.Id(id))) }
        case let .unblock(key): if let id = Int64(key) { return call.complete(blocked.remove(peerId: EnginePeer.Id(id))) }
        default: break
        }
        call.fail("invalid")
    }
}
