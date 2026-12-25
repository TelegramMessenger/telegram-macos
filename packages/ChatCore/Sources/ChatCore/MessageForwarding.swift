import ChatPermissions
import Postbox
import TelegramCore
import TelegramTheme

extension Message {
    public func possibilityForwardTo(_ peer:Peer) -> Bool {
        if !peer.canSendMessage(false) {
            return false
        } else if let peer = peer as? TelegramChannel {
            if peer.isChannel, media.first is TelegramMediaTodo {
                return false
            }
            if let media = media.first, !(media is TelegramMediaWebpage) {
                if let media = media as? TelegramMediaFile {
                    if media.isStaticSticker {
                        return !peer.hasBannedRights(.banSendStickers)
                    } else if media.isVideo && media.isAnimated {
                        return !peer.hasBannedRights(.banSendGifs)
                    }
                }
                return !peer.hasBannedRights(.banSendMedia)
            }
        }
        return true
    }
}
