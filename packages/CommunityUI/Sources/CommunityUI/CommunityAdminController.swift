import TGUIKit
import Postbox
import TelegramCore
import TelegramContext
import InputDataUI

public func CommunityAdminController(_ context: any AccountContextProtocol, communityId: PeerId, adminId: PeerId, initialParticipant: ChannelParticipant?) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(.bundled(id: "community.admins.rights", bundle: .module), environment: environment, account: context,
                            buttonTitle: CommunityAdminLoomLibrary.buttonTitle(for: initialParticipant),
                            libraries: CommunityAdminLoomLibrary.make(context: context, communityId: communityId, adminId: adminId, initialParticipant: initialParticipant)) as? ModalViewController
}
