import Cocoa
import InputDataUI
import Postbox
import TelegramCallsCore
import TelegramContext
import TGUIKit

public func JoinVoiceChatAlertController(context: any AccountContextProtocol, groupCall: GroupCallPanelData, peer: Peer, join: @escaping () -> Void) -> ModalViewController {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return ModalViewController() }
    return LoomScreens.make(
        .bundled(id: "calls.joinvoicechat", bundle: .module),
        environment: environment,
        account: context,
        state: JoinVoiceChatLoomLibrary.state(groupCall: groupCall, peer: peer),
        images: JoinVoiceChatLoomLibrary.avatar(account: context.account, peer: peer),
        onResult: { _ in join() }
    ) as? ModalViewController ?? ModalViewController()
}
