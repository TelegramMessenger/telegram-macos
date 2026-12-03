import Foundation
import Cocoa
import TGUIKit
import TelegramTheme
import ColorPalette
import Localization
import TelegramContext
import TelegramUtils
import Postbox
import SwiftSignalKit
import TelegramCore

public class ContextSendAsMenuItem : ContextMenuItem {
    
    public let peer: SendAsPeer
    public let context: (any AccountContextProtocol)
    public let isSelected: Bool
    public init(peer: SendAsPeer, context: (any AccountContextProtocol), isSelected: Bool, handler: (() -> Void)? = nil) {
        self.peer = peer
        self.context = context
        self.isSelected = isSelected
        super.init(peer.peer._asPeer().displayTitle.prefixWithDots(20), handler: handler)
        let size = NSMakeSize(25, 25)
        self.image = NSImage(size: size)
        let avatarPeer = peer.peer._asPeer()
        let signal = peerAvatarImage(account: context.account, photo: .peer(avatarPeer, avatarPeer.smallProfileImage, avatarPeer.namePeerColor, avatarPeer.displayLetters, nil, nil), displayDimensions: NSMakeSize(25 * System.backingScale, 25 * System.backingScale), font: .avatar(14), genCap: true, synchronousLoad: false, disableForum: true) |> deliverOnMainQueue
        avatarDisposable.set(signal.start(next: { [weak self] image, _ in
            if let image {
                self?.image = NSImage(cgImage: image, size: size)
            }
        }))
    }

    private let avatarDisposable = MetaDisposable()

    deinit {
        avatarDisposable.dispose()
    }

    public override var rowFields: [String: Any] {
        var fields: [String: Any] = [
            "status": ContextSendAsMenuItem.status(peer),
            "ring": isSelected,
            "lock": peer.isPremiumRequired && !context.isPremium,
        ]
        if peer.isPremiumRequired && !context.isPremium {
            let presentation = (menu as? ContextMenu)?.presentation ?? .current(theme.colors)
            fields["lockImage"] = TelegramThemeHooks.shared.image(.iconEmojiLock).precomposed(presentation.disabledTextColor)
        }
        if let image {
            fields["avatar"] = image
        }
        return fields
    }
    
    public static func status(_ peer: SendAsPeer) -> String {
        if peer.peer._asPeer().isUser {
            return L.chat.sendAsPersonalAccount
        } else if peer.peer._asPeer().isGroup || peer.peer._asPeer().isSupergroup {
            if peer.subscribers != nil {
                return L.chat.sendAsGroup(Int(peer.subscribers ?? 0))
            } else {
                return L.peer.statusGroup
            }
        } else {
            if peer.subscribers != nil {
                return L.chat.sendAsChannel(Int(peer.subscribers ?? 0))
            } else {
                return L.peer.statusChannel
            }
        }
    }

    public required convenience init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
}





