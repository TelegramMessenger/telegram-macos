import Cocoa
import TGUIKit
import Postbox
import SwiftSignalKit
import TelegramCore
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import GeneralRows
import LocalAnimations
import AvatarUI


public enum PopularItemType : Hashable {
    
    
    public func hash(into hasher: inout Hasher) {
        hasher.combine(0)
    }
    
    public static func == (lhs: PopularItemType, rhs: PopularItemType) -> Bool {
        switch lhs {
        case .savedMessages:
            if case .savedMessages = rhs {
                return true
            } else {
                return false
            }
        case let .articles(unreadCount):
            if case .articles(unreadCount) = rhs {
                return true
            } else {
                return false
            }
        case let .peer(lhsPeer, lhsBadge, lhsActive):
            if case let .peer(rhsPeer, rhsBadge, rhsActive) = rhs {
                return lhsPeer.isEqual(rhsPeer) && lhsBadge == rhsBadge && lhsActive == rhsActive
            } else {
                return false
            }
        }
    }
    
    case savedMessages(Peer)
    case articles(Int32)
    case peer(Peer, UnreadSearchBadge?, Bool)
    
    
    
}

private final class PopularPeerItem : TableRowItem {
    fileprivate let type: PopularItemType
    fileprivate let context: any AccountContextProtocol
    fileprivate let actionHandler: (PopularItemType)->Void
    init(type: PopularItemType, context: any AccountContextProtocol, action: @escaping(PopularItemType)->Void) {
        self.type = type
        self.context = context
        self.actionHandler = action
        super.init(NSZeroSize)
    }
    
    override var height: CGFloat {
        return 66
    }
    
    override var width: CGFloat {
        return 74
    }
    
    override var stableId: AnyHashable {
        return type
    }
    
    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        var items:[ContextMenuItem] = []
        let context = self.context
        switch type {
        case let .peer(peer, _, _):
            items.append(ContextMenuItem(strings().searchPopularDelete, handler: {
                _ = context.engine.peers.removeRecentPeer(peerId: peer.id).start()
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
            return searchPeerContextMenuItems(peer: peer, context: context, remove: items.first)
        case let .savedMessages(peer):
            return searchPeerReadMenuItem(context: context, peerId: peer.id) |> map { readItem in
                return readItem.map { [$0] } ?? []
            }
        default:
            break
        }
        
        
        return .single(items)
    }
    
    override func viewClass() -> AnyClass {
        return PopularPeerItemView.self
    }
    
    override var accessibilityLabel: String? {
        switch type {
        case .savedMessages:
            return strings().searchPopularSavedMessages
        case .articles:
            return strings().searchPopularArticles
        case let .peer(peer, _, _):
            return peer.displayTitle
        }
    }
    
    override var accessibilityValue: String? {
        var parts: [String] = []
        switch type {
        case let .articles(unreadCount):
            if unreadCount > 0 {
                parts.append(strings().voiceOverChatUnreadMessagesOther(Int(unreadCount)))
            }
        case let .peer(_, unreadBadge, isActive):
            if isActive {
                parts.append(strings().voiceOverCommonOnline)
            }
            switch unreadBadge {
            case let .some(.muted(count)), let .some(.unmuted(count)):
                parts.append(strings().voiceOverChatUnreadMessagesOther(Int(count)))
            default:
                break
            }
        case .savedMessages:
            break
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
    
    override var accessibilityRole: NSAccessibility.Role? {
        return .button
    }
    
    override var accessibilityIncludesChildren: Bool {
        return false
    }
    
    override func accessibilityPerformPress() -> Bool {
        actionHandler(type)
        return true
    }
}


private final class PopularPeerItemView : HorizontalRowView {
    private let imageView: AvatarControl = AvatarControl(font: .avatar(18))
    private let textView: TextView = TextView()
    private let badgeView: View = View()
    private let activeImage: ImageView = ImageView()
    private var badgeNode: BadgeNode?
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        imageView.setFrameSize(45, 45)
        addSubview(imageView)
        addSubview(textView)
        addSubview(activeImage)
        activeImage.isEventLess = true
        activeImage.isAccessibilityDecorative = true
        textView.isSelectable = false
        textView.userInteractionEnabled = false
        badgeView.userInteractionEnabled = false
        badgeView.isEventLess = true
        imageView.set(handler: { [weak self] _ in
            guard let item = self?.item as? PopularPeerItem else {return}
            item.actionHandler(item.type)
        }, for: .Click)
        
        self.container.layer?.masksToBounds = false
        self.layer?.masksToBounds = false
        
    }
//    
    override var backdorColor: NSColor {
        return .clear
    }
    
    override func set(item: TableRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        
        guard let item = item as? PopularPeerItem else {return}
        badgeView.removeFromSuperview()
        activeImage.isHidden = true
        badgeNode = nil
        let text: String
        switch item.type {
        case .savedMessages:
            let icon = theme.icons.searchSaved
            imageView.setSignal(generateEmptyPhoto(imageView.frame.size, type: .icon(colors: theme.colors.peerColors(5), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(imageView.frame.size.width - 20, imageView.frame.size.height - 20)), cornerRadius: nil), bubble: false) |> map {($0, false)})
            text = strings().searchPopularSavedMessages
        case let .articles(unreadCount):
            let icon = theme.icons.searchArticle
            imageView.setSignal(generateEmptyPhoto(imageView.frame.size, type: .icon(colors: theme.colors.peerColors(4), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(imageView.frame.size.width - 20, imageView.frame.size.height - 20)), cornerRadius: nil), bubble: false) |> map {($0, false)})
            text = strings().searchPopularArticles
            if unreadCount > 0 {
                let node = BadgeNode(NSAttributedString.initialize(string: "\(unreadCount)", color: theme.colors.underSelectedColor, font: .medium(11)), theme.chatList.badgeBackgroundColor)
                node.view = badgeView
                self.badgeNode = node
                badgeView.setFrameSize(node.size)
                addSubview(badgeView)
            } else {
                badgeView.removeFromSuperview()
            }
        case let .peer(peer, unreadBadge, isActive):
            imageView.setPeer(account: item.context.account, peer: peer)
            text = peer.compactDisplayTitle
            
            activeImage.isHidden = !isActive
            activeImage.image = theme.icons.hintPeerActive
            activeImage.sizeToFit()
            
            if let unreadBadge = unreadBadge {
                let isMuted: Bool
                let count: Int32?
                switch unreadBadge {
                case let .muted(c):
                    isMuted = true
                    count = c
                case let .unmuted(c):
                    isMuted = false
                    count = c
                case .none:
                    isMuted = true
                    count = nil
                }
                if let unreadCount = count {
                    let mutedTextColor = theme.colors.parent.isMonochrome ? theme.chatList.badgeMutedTextColor : .white
                    let node = BadgeNode(.initialize(string: "\(unreadCount)", color: isMuted ? mutedTextColor : theme.colors.underSelectedColor, font: .medium(11)), isMuted ? theme.chatList.badgeMutedBackgroundColor : theme.chatList.badgeBackgroundColor)
                    node.view = badgeView
                    self.badgeNode = node
                    badgeView.setFrameSize(node.size)
                    addSubview(badgeView)
                } else {
                    badgeView.removeFromSuperview()
                }
            } else {
                 badgeView.removeFromSuperview()
            }
        }
        let layout = TextViewLayout(.initialize(string: text, color: theme.colors.text, font: .normal(11)), maximumNumberOfLines: 1)
        layout.measure(width: frame.width - 2)
        textView.update(layout)
        
        
        self.needsLayout = true
    }
    
    override func layout() {
        super.layout()
        imageView.centerX(addition: -4)
        textView.centerX(y: imageView.frame.maxY + 5, addition: -4)
        badgeView.setFrameOrigin(imageView.frame.maxX - badgeView.frame.width / 2, 0)
        activeImage.setFrameOrigin(imageView.frame.maxX - activeImage.frame.width - 1, imageView.frame.maxY - 12)
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

public class PopularPeersRowItem: GeneralRowItem {

    public let peers: [Peer]
    fileprivate let context: any AccountContextProtocol
    fileprivate let unreadArticles: Int32
    fileprivate let selfPeer: Peer
    fileprivate let actionHandler: (PopularItemType)->Void
    fileprivate let articlesEnabled: Bool
    fileprivate let unread: [PeerId : UnreadSearchBadge]
    fileprivate let online: [PeerId: Bool]
    public init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, selfPeer: Peer, articlesEnabled: Bool, unreadArticles: Int32, peers:[Peer], unread: [PeerId : UnreadSearchBadge], online: [PeerId: Bool], action: @escaping(PopularItemType)->Void) {
        self.peers = Array(peers.prefix(15))
        self.context = context
        self.unread = unread
        self.online = online
        self.articlesEnabled = articlesEnabled
        self.selfPeer = selfPeer
        self.actionHandler = action
        self.unreadArticles = unreadArticles
        super.init(initialSize, height: 84, stableId: stableId)
    }
    
    public override func viewClass() -> AnyClass {
        return PopularPeersRowView.self
    }
    
    public override var accessibilityLabel: String? {
        return strings().searchSeparatorPopular
    }
    
}


private final class PopularPeersRowView : TableRowView {
    

    
    private let tableView: HorizontalTableView
    private let separator: View = View()
    required init(frame frameRect: NSRect) {
        tableView = HorizontalTableView(frame: NSMakeRect(0, 10, frameRect.width, frameRect.height - 10))
        super.init(frame: frameRect)
        addSubview(tableView)
        addSubview(separator)
        
        tableView.getBackgroundColor = {
            .clear
        }
    }
    
    override func layout() {
        super.layout()
        tableView.frame = NSMakeRect(0, 10, frame.width, frame.height - 10)
        separator.frame = NSMakeRect(frame.width - .borderSize, 0, .borderSize, frame.height)
    }
    
    override var backdorColor: NSColor {
        return .clear
    }
    
    override func set(item: TableRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        
        
        tableView.beginTableUpdates()
        tableView.removeAll(animation: .effectFade)
        
        _ = tableView.addItem(item: GeneralRowItem(.zero, height: 5, stableId: arc4random64(), backgroundColor: .clear))
        
        guard let item = item as? PopularPeersRowItem else {return}
        _ = tableView.addItem(item: PopularPeerItem(type: .savedMessages(item.selfPeer), context: item.context, action: item.actionHandler))
        if item.articlesEnabled {
            _ = tableView.addItem(item: PopularPeerItem(type: .articles(item.unreadArticles), context: item.context, action: item.actionHandler))
        }
        
        for peer in item.peers {
            _ = tableView.addItem(item: PopularPeerItem(type: .peer(peer, item.unread[peer.id], item.online[peer.id] ?? false), context: item.context, action: item.actionHandler))
        }
                
        tableView.endTableUpdates()
        separator.backgroundColor = theme.colors.border
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
