import LoomCore
import TelegramCore

struct ClientInvite {
    let title: String
    let about: String
    let members: Int
    let isChannel: Bool
    let needsApproval: Bool

    func dialog(_ strings: Environment) -> ClientDialog {
        let count = members > 0 ? strings.formatted(isChannel ? "Peer.Status.Subscribers" : "Peer.Status.Member", [.int(members)]) ?? "" : ""
        let request = needsApproval ? strings.localized(isChannel ? "RequestJoin.Desc.Channel" : "RequestJoin.Desc.Group") : ""
        return ClientDialog(title: title, text: [count, about, request].filter { !$0.isEmpty }.joined(separator: "\n\n"), ok: strings.localized(needsApproval ? "RequestJoin.Button" : "JoinLink.Join"))
    }
}

extension ClientInvite {
    init(_ invite: ExternalJoiningChatState.Invite) {
        self.init(title: invite.title, about: invite.about ?? "", members: Int(invite.participantsCount), isChannel: invite.flags.isBroadcast, needsApproval: invite.flags.requestNeeded)
    }
}
