import AppKit
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

enum JoinVoiceChatLoomLibrary {
    static func state(groupCall: GroupCallPanelData, peer: Peer) -> [String: Value] {
        [
            "title": .string(groupCall.info?.title ?? peer.displayTitle),
            "participants": .int(groupCall.participantCount),
        ]
    }

    static func avatar(account: Account, peer: Peer) -> LoomImageSource {
        JoinVoiceChatAvatar(account: account, peer: peer)
    }
}

final class JoinVoiceChatAvatar: LoomImageSource {
    static let name = "joinVoiceChat:avatar"

    let account: Account
    let peer: Peer

    init(account: Account, peer: Peer) {
        self.account = account
        self.peer = peer
    }

    func handles(_ name: String) -> Bool {
        name == JoinVoiceChatAvatar.name
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard handles(name) else { return nil }
        let disposable = (signal(size: size, scale: scale) |> deliverOnImageDisplayQueue).start(next: { image, animated in
            update(image, animated)
        })
        return LoomImageRequest { disposable.dispose() }
    }

    private func signal(size: CGSize, scale: CGFloat) -> Signal<(CGImage?, Bool), NoError> {
        if let user = peer as? TelegramUser, user.firstName == nil && user.lastName == nil {
            let icon = theme.icons.deletedAccount
            let type: EmptyAvatartType = .icon(colors: theme.colors.peerColors(Int(peer.id.id._internalGetInt64Value() % 7)), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(min(50, size.width - 20), min(size.height - 20, 50))), cornerRadius: nil)
            return generateEmptyPhoto(size, type: type, bubble: peer.isMonoForum) |> map { ($0, false) }
        }
        let isForum = peer.isForumOrMonoForum || peer is TelegramCommunity
        let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil)
        return peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: .avatar(20), synchronousLoad: false, disableForum: !isForum, forceForum: peer is TelegramCommunity)
    }
}
