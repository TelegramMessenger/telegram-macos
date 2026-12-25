import Postbox
import TelegramCore

package enum PinnedMessagesPanel: Equatable {
    case unpinAll(Int), hide, close

    package init(peer: Peer?, count: Int, allowedInDialog: Bool) {
        self = count == 0 ? .close : Self.canUnpin(in: peer, allowedInDialog: allowedInDialog) ? .unpinAll(count) : .hide
    }

    package static func canUnpin(in peer: Peer?, allowedInDialog: Bool) -> Bool {
        switch peer {
        case let channel as TelegramChannel: return channel.hasPermission(.pinMessages)
        case let group as TelegramGroup: return !group.hasBannedPermission(.banPinMessages)
        case is TelegramSecretChat: return false
        default: return allowedInDialog
        }
    }
}
