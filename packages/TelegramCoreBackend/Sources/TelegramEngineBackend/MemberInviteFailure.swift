import Postbox
import TelegramCore

public enum MemberInviteFailure: Equatable {
    case none
    case privacy(ids: [PeerId], forbidden: [TelegramForbiddenInvitePeer])
    case bot(PeerId)

    public init(_ errors: [(PeerId, AddChannelMemberError)]) {
        var privacyIds: [PeerId] = [], forbidden: [TelegramForbiddenInvitePeer] = [], firstBot: PeerId?
        for (id, error) in errors {
            switch error {
            case let .restricted(peer): (privacyIds, forbidden) = (privacyIds + [id], forbidden + (peer.map { [$0] } ?? []))
            case .notMutualContact, .limitExceeded, .tooMuchJoined, .generic, .kicked: privacyIds.append(id)
            case let .bot(peerId): firstBot = firstBot ?? peerId
            case .botDoesntSupportGroups, .tooMuchBots: break
            }
        }
        self = privacyIds.isEmpty ? firstBot.map(Self.bot) ?? .none : .privacy(ids: privacyIds, forbidden: forbidden)
    }
}
