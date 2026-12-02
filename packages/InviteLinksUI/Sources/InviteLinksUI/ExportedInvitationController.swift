import InputDataUI
import Postbox
import TGUIKit
import TelegramContext
import TelegramCore

public func ExportedInvitationController(invitation: _ExportedInvitation, peerId: PeerId, isChannel: Bool, accountContext: any AccountContextProtocol, manager: InviteLinkPeerManager, context: (joined: PeerInvitationImportersContext, requested: PeerInvitationImportersContext)) -> ModalViewController? {
    guard let environment = (accountContext as? LoomUIContextProviding)?.loomUI else { return nil }
    let config = InviteDetailsLoomLibrary.make(context: accountContext, invitation: invitation, peerId: peerId, isChannel: isChannel, manager: manager, joined: context.joined, requested: context.requested)
    return LoomScreens.make(.bundled(id: "invite.details", bundle: .module), environment: environment, account: accountContext, title: invitation.title, libraries: config.libraries, images: config.images) as? ModalViewController
}
