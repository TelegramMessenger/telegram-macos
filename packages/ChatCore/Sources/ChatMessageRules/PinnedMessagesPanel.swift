import TelegramCore

package enum PinnedMessagesPanel: Equatable {
    case unpinAll(Int), hide, close

    package init(peer: EnginePeer?, count: Int, allowedInDialog: Bool) {
        self = count == 0 ? .close : Self.canUnpin(in: peer, allowedInDialog: allowedInDialog) ? .unpinAll(count) : .hide
    }

    package static func canUnpin(in peer: EnginePeer?, allowedInDialog: Bool) -> Bool {
        switch peer {
        case let .channel(channel)?: return channel.hasPermission(.pinMessages)
        case let .legacyGroup(group)?: return !group.hasBannedPermission(.banPinMessages)
        case .secretChat?: return false
        default: return allowedInDialog
        }
    }
}
