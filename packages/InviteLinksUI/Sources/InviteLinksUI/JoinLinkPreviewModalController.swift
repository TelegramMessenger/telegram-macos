import AppAnalytics
import InputDataUI
import Postbox
import TelegramContext
import TelegramCore
import TGUIKit

public func JoinLinkPreviewModalController(_ context: any AccountContextProtocol, hash: String, join: ExternalJoiningChatState, analyticsContext: AnalyticsContext? = nil, interaction: @escaping (Peer) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return InviteJoinLoomLibrary.withPresentation(context, inherited: analyticsContext) { origin in
        let preview = JoinLinkPreviewLoomLibrary.make(context: context, hash: hash, join: join, origin: origin, interaction: interaction)
        return LoomScreens.make(.bundled(id: "invite.joinPreview", bundle: .module), environment: environment, account: context, title: " ", libraries: preview.libraries, modal: { screen, interactions, size in
            JoinLinkPreviewLoomLibrary.modal(screen, interactions: interactions, size: size, origin: origin)
        }, onResult: preview.onResult) as? ModalViewController
    }
}
