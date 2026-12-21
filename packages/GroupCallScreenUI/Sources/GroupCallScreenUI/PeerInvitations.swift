import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

func permanentExportedInvitation(context: any AccountContextProtocol, peerId: PeerId) -> Signal<ExportedInvitation?, NoError> {
    context.account.postbox.transaction { tx -> ExportedInvitation? in
        let cached = tx.getPeerCachedData(peerId: peerId)
        return (cached as? CachedChannelData)?.exportedInvitation ?? (cached as? CachedGroupData)?.exportedInvitation
    } |> mapToSignal { $0.map(Signal.single) ?? context.engine.peers.revokePersistentPeerExportedInvitation(peerId: peerId) }
}
