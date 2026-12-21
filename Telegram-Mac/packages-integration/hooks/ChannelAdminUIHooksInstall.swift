import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramCoreBackend
import TelegramMedia

func installChannelAdminUIHooks() {
    AppActions.register(.channelAdminPlayAudio) { context, audio in showInlineAudioPlayer(audio, context) }
    AppActions.register(.channelAdminCandidate) { context, request in
        let (peerId, title) = request
        let participants = Atomic<[PeerId: RenderedChannelParticipant]>(value: [:])
        let source: PeerPickerSource = peerId.namespace == Namespaces.Peer.CloudGroup
            ? .groupMembers(peerId: peerId, participants: participants)
            : .channelMembers(peerId: peerId, manager: context.peerChannelMemberCategoriesContextsManager, participants: participants)
        return LoomPeerPicker.present(window: context.window, context: context, title: title, source: source, limit: 1) |> map { peerIds in
            guard let adminId = peerIds.first else { return nil }
            return (adminId, participants.with { $0[adminId]?.participant })
        }
    }
}
