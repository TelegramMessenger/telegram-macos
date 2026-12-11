import Postbox
#if SHARE
import TelegramUtilsShare
#else
import TelegramUtils
#endif

extension Peer {
    public var displayLetters: [String] {
        return peerDisplayLetters(self)
    }

    var isForum: Bool {
        return peerIsChannelForum(self)
    }
}
