import Foundation
import InputDataUI
import TelegramContext
import TelegramCore
import TelegramUtils
import LoomAppKit

enum PeerInfoVerifyLoom {
    static let source = LoomScreenSource.bundled(id: "peer.info.verify", bundle: .module)
    static let height: CGFloat = 40

    static func footer(context: any AccountContextProtocol, peer: EnginePeer, fileId: Int64) -> ModalAlertData.Footer {
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: nil, placeholderFont: { _ in .avatar(10) })
        avatars.update([peer._asPeer()])
        let region = ModalAlertData.LoomRegion(
            source: source,
            state: ["title": .string(peer._asPeer().displayTitle), "avatar": .string(LoomPeerAvatars.name(peer.id)), "fileId": .string(String(fileId))],
            height: { _ in height },
            account: context,
            images: avatars
        )
        return ModalAlertData.Footer(id: "footer", loom: region)
    }
}
