import Cocoa
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

final class OwnershipTransferLoomLibrary: LoomImageSource {
    struct Peers {
        let context: any AccountContextProtocol
        let from: Peer
        let to: Peer
    }

    private var account: ObjectIdentifier?
    private var avatars: (any AlertsPeerAvatarSource)?

    func record(_ header: ModalAlertData.Header.Content?) -> Value {
        guard case let .ownershipTransfer(peers)? = header else {
            account = nil
            avatars = nil
            return .null
        }

        let id = ObjectIdentifier(peers.context.account)
        if id != account {
            account = id
            avatars = AlertsUIHooks.shared.makePeerAvatarSource(peers.context.account)
        }
        avatars?.replacePeers([peers.from, peers.to])
        let fromName = avatars?.imageName(for: peers.from.id) ?? ""
        let toName = avatars?.imageName(for: peers.to.id) ?? ""
        return .record([
            "from": .string(fromName),
            "to": .string(toName),
            "fromTitle": .string(peers.from.displayTitle),
            "toTitle": .string(peers.to.displayTitle),
        ])
    }

    func handles(_ name: String) -> Bool {
        avatars?.handles(name) ?? false
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        avatars?.loadImage(name, size: size, scale: scale, update: update)
    }
}
