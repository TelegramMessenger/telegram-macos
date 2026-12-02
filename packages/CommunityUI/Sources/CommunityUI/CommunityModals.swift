import Cocoa
import TGUIKit
import Postbox
import TelegramContext
import InputDataUI

public func CommunityPrivateChatController(context: any AccountContextProtocol, chatPeer: Peer?, requestedBy: Peer?, memberCount: Int32?, messageOwner: @escaping () -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = CommunityPrivateChatLoomLibrary.make(context: context, chatPeer: chatPeer, requestedBy: requestedBy, memberCount: memberCount, messageOwner: messageOwner)
    return LoomScreens.make(.bundled(id: "community.private_chat", bundle: .module), environment: environment, account: context,
                            state: screen.state, images: screen.images, meta: screen.meta, onResult: screen.onResult) as? ModalViewController
}
