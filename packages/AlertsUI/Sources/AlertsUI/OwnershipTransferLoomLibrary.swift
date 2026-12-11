import Cocoa
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramUtils

final class OwnershipTransferLoomLibrary: LoomImageSource {
    typealias Peers = ModalAlertData.Header.OwnershipTransferPeers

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
        return .record([
            "from": peerRecord(peers.from),
            "to": peerRecord(peers.to),
        ])
    }

    private func peerRecord(_ peer: Peer) -> Value {
        let image = avatars?.imageName(for: peer.id)
        var fields: [String: Value] = ["image": image.map(Value.string) ?? .null]
        switch peer {
        case let user as TelegramUser:
            fields["user"] = .record([
                "firstName": user.firstName.map(Value.string) ?? .null,
                "lastName": user.lastName.map(Value.string) ?? .null,
                "phone": user.phone.map(Value.string) ?? .null,
                "anonymous": .bool(user.id.isAnonymousSavedMessages),
            ])
        case let group as TelegramGroup:
            fields["title"] = .string(group.title)
        case let channel as TelegramChannel:
            fields["title"] = .string(channel.title)
        case let community as TelegramCommunity:
            fields["title"] = .string(community.title)
        case let filter as TelegramFilterCategory:
            fields["title"] = filter.displayTitle.map(Value.string)
        case let repost as TelegramStoryRepostPeerObject:
            fields["title"] = repost.displayTitle.map(Value.string)
            fields["repost"] = .bool(true)
        default:
            break
        }
        return .record(fields)
    }

    func handles(_ name: String) -> Bool {
        avatars?.handles(name) ?? false
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        avatars?.loadImage(name, size: size, scale: scale, update: update)
    }
}
