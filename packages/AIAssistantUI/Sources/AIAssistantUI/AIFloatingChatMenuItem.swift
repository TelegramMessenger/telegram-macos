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
    }

    required convenience init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func rowItem(presentation: AppMenu.Presentation, interaction: AppMenuBasicItem.Interaction) -> TableRowItem {
        return AIFloatingChatMenuRowItem(.zero, item: self, interaction: interaction, presentation: presentation)
    }
}

private final class AIFloatingChatMenuRowItem: AppMenuRowItem {
    static let spinnerSize: CGFloat = 14
    let busy: Bool
    let unread: TextViewLayout?
    private let disposable = MetaDisposable()

    init(_ initialSize: NSSize, item: AIFloatingChatMenuItem, interaction: AppMenuBasicItem.Interaction, presentation: AppMenu.Presentation) {
        self.busy = item.busy
        if item.unread > 0, !item.busy {
            let layout = TextViewLayout(.initialize(string: item.unread > 99 ? "99+" : "\(item.unread)", color: theme.colors.underSelectedColor, font: .medium(.small)))
            layout.measure(width: .greatestFiniteMagnitude)
            self.unread = layout
        } else {
            self.unread = nil
        }
        let symbolImage = AIAssistantChats.symbol(item.symbol, color: presentation.primaryColor(item), size: 13).map { NSImage(cgImage: $0, size: $0.backingSize) }
        item.image = item.peerId == nil ? symbolImage : NSImage(size: NSMakeSize(18, 18))

        super.init(initialSize, item: item, interaction: interaction, presentation: presentation)

        guard let peerId = item.peerId else {
            return
        }
        let account = item.context.account
        let signal = account.postbox.transaction { transaction -> Peer? in
            return transaction.getPeer(PeerId(peerId))
        } |> mapToSignal { peer -> Signal<(CGImage?, Bool), NoError> in
            guard let peer else {
                return .single((nil, false))
            }
            return peerAvatarImage(account: account, photo: .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil), displayDimensions: NSMakeSize(18 * System.backingScale, 18 * System.backingScale), font: .avatar(8), genCap: true, synchronousLoad: false)
        } |> deliverOnMainQueue
        disposable.set(signal.start(next: { [weak item] image, _ in
            if let image {
                item?.image = NSImage(cgImage: image, size: NSMakeSize(18, 18))
            } else if let symbolImage {
                item?.image = symbolImage
            }
        }))
    }

    deinit {
        disposable.dispose()
    }

    var accessoryWidth: CGFloat {
        if busy {
            return AIFloatingChatMenuRowItem.spinnerSize
        }
        if let unread {
            return max(16, unread.layoutSize.width + 8)
        }
        return 0
    }

    override var effectiveSize: NSSize {
        var size = super.effectiveSize
        if accessoryWidth > 0 {
            size.width += accessoryWidth + leftInset
        }
        return size
    }

    override var accessibilityValue: String? {
        if busy {
            return strings().aiFloatingChatMenuItemInProgress
        }
        if unread != nil {
            return strings().aiFloatingChatMenuItemUnreadMessages
        }
        return super.accessibilityValue
    }

    override func viewClass() -> AnyClass {
        return AIFloatingChatMenuRowView.self
    }
}

private final class AIFloatingChatMenuRowView: AppMenuRowView {
    private var spinner: ProgressIndicator?
    private var badge: View?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? AIFloatingChatMenuRowItem else {
            return
        }
        if item.busy {
            let current: ProgressIndicator
            if let spinner {
                current = spinner
            } else {
                let size = AIFloatingChatMenuRowItem.spinnerSize
                current = ProgressIndicator(frame: NSMakeRect(0, 0, size, size))
                current.isEventLess = true
                contentView.addSubview(current)
                spinner = current
            }
            current.progressColor = item.presentation.secondaryColor(item.item)
        } else if let spinner {
            spinner.removeFromSuperview()
            self.spinner = nil
        }
        if let unread = item.unread {
            let current: View
            if let badge {
                current = badge
            } else {
                current = View()
                current.isEventLess = true
                contentView.addSubview(current)
                badge = current
            }
            current.subviews.forEach { $0.removeFromSuperview() }
            let text = TextView()
            text.userInteractionEnabled = false
            text.isSelectable = false
            text.update(unread)
            current.addSubview(text)
            current.setFrameSize(NSMakeSize(item.accessoryWidth, 16))
            current.layer?.cornerRadius = 8
            current.backgroundColor = theme.colors.accent
            text.center()
        } else if let badge {
            badge.removeFromSuperview()
            self.badge = nil
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let item = item as? AIFloatingChatMenuRowItem else {
            return
        }
        var right = rightX
        if item.item.state == .on {
            right -= item.selectedSize.width + 6
        }
        spinner?.centerY(x: right - (spinner?.frame.width ?? 0))
        badge?.centerY(x: right - (badge?.frame.width ?? 0))
    }
}
