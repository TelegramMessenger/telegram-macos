import Foundation
import Cocoa
import TGUIKit
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils
import TelegramTheme

public class ContextAccountMenuItem : ContextMenuItem {

    public let account: AccountWithInfo
    private let context: any AccountContextProtocol
    public let showBadge: Bool
    public init(account: AccountWithInfo, context: any AccountContextProtocol, showBadge: Bool = true, handler: (() -> Void)? = nil) {
        self.account = account
        self.context = context
        self.showBadge = showBadge
        super.init(account.peer.displayTitle.prefixWithDots(20), handler: handler)
        self.image = NSImage(size: NSMakeSize(18, 18))
        let signal = peerAvatarImage(account: account.account, photo: .peer(account.peer, account.peer.smallProfileImage, account.peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(account.peer), nil, nil), displayDimensions: NSMakeSize(18 * System.backingScale, 18 * System.backingScale), font: .avatar(13), genCap: true, synchronousLoad: false) |> deliverOnMainQueue
        avatarDisposable.set(signal.start(next: { [weak self] image, _ in
            if let image {
                self?.image = NSImage(cgImage: image, size: NSMakeSize(18, 18))
            }
        }))
    }

    private let avatarDisposable = MetaDisposable()
    private var badgeNode: GlobalBadgeNode?

    deinit {
        avatarDisposable.dispose()
    }

    public override var rowFields: [String: Any] {
        guard showBadge else { return [:] }
        if badgeNode == nil {
            let node = GlobalBadgeNode(account.account, sharedContext: context.sharedContext, getColor: { _ in
                theme.colors.accent
            })
            node.customLayout = true
            node.onUpdate = { [weak self] in
                self?.redraw?()
            }
            badgeNode = node
        }
        let count = badgeNode?.unreadCount ?? 0
        return ["badge": count > 0 ? Int(count).prettyNumber : "", "badgeSpace": true]
    }

    public required convenience init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

}





