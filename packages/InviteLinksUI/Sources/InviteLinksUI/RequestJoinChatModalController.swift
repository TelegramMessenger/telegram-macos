import AppAnalytics
import InputDataUI
import Postbox
import TGUIKit
import TelegramContext
import TelegramCore

public func RequestJoinChatModalController(context: any AccountContextProtocol, joinhash: String, invite: ExternalJoiningChatState.Invite, analyticsContext: AnalyticsContext? = nil, interaction: @escaping (Peer) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return InviteJoinLoomLibrary.withPresentation(context, inherited: analyticsContext) { origin in
        LoomScreens.make(.bundled(id: "invite.requestJoin", bundle: .module), environment: environment, account: context, title: invite.title, state: InviteJoinLoomLibrary.state(invite), libraries: InviteJoinLoomLibrary.make(context: context, hash: joinhash, interaction: interaction), modal: { screen, interactions, size in
            InviteJoinLoomLibrary.makeModal(screen, interactions: interactions, size: size, context: context, invite: invite, origin: origin)
        }) as? ModalViewController
    }
}
