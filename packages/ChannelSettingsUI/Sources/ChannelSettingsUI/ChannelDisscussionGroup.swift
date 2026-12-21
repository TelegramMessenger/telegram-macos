import LoomAppKit
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI

public func ChannelDiscussionSetupController(context: any AccountContextProtocol, peer: Peer) -> LoomScreenHost? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    return LoomScreens.make(
        .bundled(id: "channel.discussion", bundle: .module),
        environment: environment,
        account: context,
        title: peer.isChannel ? L.discussionController.channelTitle : L.discussionController.groupTitle,
        state: ["isChannel": .bool(peer.isChannel), "peerId": .string(String(peer.id.toInt64())), "peerTitle": .string(peer.displayTitle)]
    ) as? LoomScreenHost
}
