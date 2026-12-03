import Localization
import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import TelegramTheme

final class AIFloatingChatMenuItem: ContextMenuItem {
    fileprivate let context: any AccountContextProtocol
    fileprivate let peerId: Int64?
    fileprivate let symbol: String
    fileprivate let busy: Bool
    fileprivate let unread: Int

    init(_ title: String, context: any AccountContextProtocol, peerId: Int64?, symbol: String, busy: Bool, unread: Int, selected: Bool, handler: @escaping () -> Void) {
        self.context = context
        self.peerId = peerId
        self.symbol = symbol
        self.busy = busy
        self.unread = unread
        super.init(title, handler: handler, state: selected ? .on : nil)
        let presentation = AppMenu.Presentation.current(theme.colors)
        let symbolImage = AIAssistantChats.symbol(symbol, color: presentation.primaryColor(self), size: 13).map { NSImage(cgImage: $0, size: $0.backingSize) }
        self.image = peerId == nil ? symbolImage : NSImage(size: NSMakeSize(18, 18))
        guard let peerId else {
            return
        }
        let account = context.account
        let signal = account.postbox.transaction { transaction -> Peer? in
            return transaction.getPeer(PeerId(peerId))
        } |> mapToSignal { peer -> Signal<(CGImage?, Bool), NoError> in
            guard let peer else {
                return .single((nil, false))
            }
            return peerAvatarImage(account: account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil), displayDimensions: NSMakeSize(18 * System.backingScale, 18 * System.backingScale), font: .avatar(8), genCap: true, synchronousLoad: false)
        } |> deliverOnMainQueue
        avatarDisposable.set(signal.start(next: { [weak self] image, _ in
            if let image {
                self?.image = NSImage(cgImage: image, size: NSMakeSize(18, 18))
            } else if let symbolImage {
                self?.image = symbolImage
            }
        }))
    }

    private let avatarDisposable = MetaDisposable()

    deinit {
        avatarDisposable.dispose()
    }

    override var rowFields: [String: Any] {
        let gap: CGFloat = state == .on ? 6 : 0
        if busy {
            let presentation = (menu as? ContextMenu)?.presentation ?? .current(theme.colors)
            let color = presentation.secondaryColor(self)
            return [
                "accessory": ["spinner": true, "color": color, "width": 14, "height": 14, "gap": gap] as [String: Any],
                "extra": 9 - gap,
            ]
        }
        if unread > 0 {
            return [
                "accessory": ["text": unread > 99 ? "99+" : "\(unread)", "color": theme.colors.underSelectedColor, "gap": gap] as [String: Any],
                "extra": 9 - gap,
            ]
        }
        return [:]
    }

    required convenience init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

}




