import InputDataUI
import LoomCore
import Postbox
import TelegramContext
import TGUIKit

func DiscussionSetModalController(context: any AccountContextProtocol, channel: Peer, group: Peer, onResult: @escaping (Value) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let (state, images) = DiscussionSetLoomLibrary.make(context: context, channel: channel, group: group)
    return LoomScreens.make(
        .bundled(id: "channel.discussion.set", bundle: .module),
        environment: environment,
        account: context,
        state: state,
        images: images,
        onResult: onResult
    ) as? ModalViewController
}
