import Cocoa
import Postbox
import TelegramCore
import SwiftSignalKit
import TGUIKit
import Localization
import TelegramTheme
import TelegramUtils

public func protectedCopyText(_ peer: Peer) -> String {
    if peer.isGroup || peer.isSupergroup {
        return L.copyRestricted.group
    } else if peer is TelegramUser {
        return L.copyRestricted.chat
    } else {
        return L.copyRestricted.channel
    }
}

public func showProtectedCopyAlert(_ message: Message, for window: Window) {
    if let peer = message.peers[message.id.peerId] {
        showModalText(for: window, text: message.paidContent != nil ? L.context.copyPaidMediaRestricted : protectedCopyText(peer))
    }
}

public func showProtectedCopyAlert(_ peer: Peer, for window: Window) {
    showModalText(for: window, text: protectedCopyText(peer))
}

public func showSuccess(window: Window) {
    _ = showModalSuccess(for: window, icon: theme.icons.successModalProgress, delay: 2.0).start()
}
