import InputDataUI
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

final class InactiveChannelsPage: LoomBoundLibrary, LoomPageBackend {
    private var shown: [EnginePeer] = []

    init?(_: LoomScreenArguments) {}

    func observe(_ read: LoomReadRequest, _: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .inactiveChannels else { return nil }
        return combineLatest(queue: .mainQueue(), backend.engine.peers.inactiveChannelList(), backend.hooks.visibility |> take(1)).start(next: { [weak self] channels, visibility in
            let channels = channels.filter { visibility.isVisible($0.peer.id) }, peers = channels.map(\.peer)
            self?.shown = peers
            emit(LoomAppDataUpdate(.list(channels.map { channel in
                LoomAppDataInviteRecords.peerName(channel.peer, id: channel.peer.id.toInt64(), avatar: channel.peer.id.avatarName, fields: ["lastActivityDate": .integer(channel.lastActivityDate)])
            }), native: peers.map { $0._asPeer() }))
        }).dispose
    }

    func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .leaveChannels(ids) = write.fields else { return false }
        let left = shown.filter { ids.contains(.peerKey($0.id)) }, peers = backend.engine.peers
        guard !left.isEmpty else { call.fail("failed"); return true }
        let held = backend.hooks.analytics(call)()
        call.complete(peers.ensurePeersAreLocallyAvailable(peers: left) |> then(peers.removePeerChats(peerIds: left.map(\.id))) |> afterDisposed { withExtendedLifetime(held) {} })
        return true
    }
}
