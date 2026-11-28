import Cocoa
import TGUIKit
import Postbox
import TelegramCore

import SwiftSignalKit
import GeneralRows
import Localization
import TelegramContext
import TelegramUtils
import TelegramTheme
import TelegramIconsTheme
import AvatarUI

public class MessageSharedRowItem: GeneralRowItem {
    fileprivate let viewsCountLayout: TextViewLayout
    fileprivate let sharesCountLayout: TextViewLayout?
    fileprivate let likesCountLayout: TextViewLayout?

    fileprivate let dateLayout: TextViewLayout
    fileprivate let titleLayout: TextViewLayout
    fileprivate let forward: StoryStatsPublicForwardsContext.State.Forward
    fileprivate let context: any AccountContextProtocol
    public init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, forward: StoryStatsPublicForwardsContext.State.Forward, viewType: GeneralViewType, action: @escaping()->Void) {
        self.context = context
        self.forward = forward
        
        let title: String
        let date: String
        switch forward {
        case let .message(message):
            title = message._asMessage().effectiveAuthor?.displayTitle ?? ""
            date = stringForFullDate(timestamp: message.timestamp)
        case let .story(peer, storyItem):
            title = peer._asPeer().displayTitle
            date = stringForFullDate(timestamp: storyItem.timestamp)
        }
    
        self.titleLayout = TextViewLayout(.initialize(string: title, color: theme.colors.text, font: .medium(.text)), maximumNumberOfLines: 1)
        self.dateLayout = TextViewLayout(.initialize(string: date, color: theme.colors.grayText, font: .normal(.text)), maximumNumberOfLines: 1)

        let views: Int
        let shares: Int32
        let likes: Int32
        switch forward {
        case let .message(message):
            views = Int(message._asMessage().channelViewsCount ?? 0)
            shares = 0
            likes = message._asMessage().reactionsAttribute?.reactions.reduce(0, { $0 + $1.count }) ?? 0
        case let .story(_, storyItem):
            views = storyItem.views?.seenCount ?? 0
            shares = Int32(storyItem.views?.forwardCount ?? 0)
            likes = Int32(storyItem.views?.reactedCount ?? 0)
        }
                
        let viewsString = strings().channelStatsViewsCountOther(views).replacingOccurrences(of: "\(views)", with: views.formattedWithSeparator)
        
        viewsCountLayout = TextViewLayout(.initialize(string: viewsString, color: theme.colors.text, font: .normal(.short)),maximumNumberOfLines: 1)
        
        if shares > 0 {
            sharesCountLayout = TextViewLayout(.initialize(string: shares.formattedWithSeparator, color: theme.colors.grayText, font: .normal(.short)),maximumNumberOfLines: 1)
        } else {
            sharesCountLayout = nil
        }
        if likes > 0 {
            likesCountLayout = TextViewLayout(.initialize(string: likes.formattedWithSeparator, color: theme.colors.grayText, font: .normal(.short)),maximumNumberOfLines: 1)
        } else {
            likesCountLayout = nil
        }
        
        super.init(initialSize, height: 46, stableId: stableId, viewType: viewType, action: action)
    }
    
    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        
        viewsCountLayout.measure(width: .greatestFiniteMagnitude)
        sharesCountLayout?.measure(width: .greatestFiniteMagnitude)
        likesCountLayout?.measure(width: .greatestFiniteMagnitude)

        let titleAndDateWidth: CGFloat = blockWidth - viewType.innerInset.left - viewType.innerInset.right - 34 - 10 - 15
        
        titleLayout.measure(width: titleAndDateWidth)
        dateLayout.measure(width: titleAndDateWidth)

        return true
    }
    
    public override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(titleLayout.attributedString)
    }

    public override var accessibilityValue: String? {
        let parts: [String?] = [TGUIKitAccessibility.spokenText(dateLayout.attributedString), TGUIKitAccessibility.spokenText(viewsCountLayout.attributedString), sharesCountLayout.map(\.attributedString).map(TGUIKitAccessibility.spokenText), likesCountLayout.map(\.attributedString).map(TGUIKitAccessibility.spokenText)]
        return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    public override var accessibilityRole: NSAccessibility.Role? {
        return .button
    }

    public override var accessibilityIncludesChildren: Bool {
        return false
    }

    public override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }

    public override func viewClass() -> AnyClass {
        return MessageSharedRowView.self
    }
}


private final class MessageSharedRowView : GeneralContainableRowView {
    private let dateView = TextView()
    private let titleView = TextView()
    
    private let viewCountView = TextView()
    
    private var sharesCountView: CounterView?
    private var likesCountView: CounterView?

    
    private var imageView: AvatarControl = AvatarControl(font: .avatar(15))
    private var haloView: AvatarStoryIndicatorComponent.IndicatorView?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(dateView)
        addSubview(titleView)
        addSubview(imageView)
        addSubview(viewCountView)
        viewCountView.userInteractionEnabled = false
        viewCountView.isSelectable = false

        titleView.userInteractionEnabled = false
        titleView.isSelectable = false
        titleView.isEventLess = true
        
        dateView.userInteractionEnabled = false
        dateView.isSelectable = false
        dateView.isEventLess = true
        
        imageView.setFrameSize(NSMakeSize(30, 30))
        
        containerView.setStateChangeHandler { [weak self] in
            self?.updateColors()
        }
        
        containerView.set(handler: { [weak self] _ in
            guard let item = self?.item as? MessageSharedRowItem else {
                return
            }
            item.action()
        }, for: .Click)
    }
    
    override func layout() {
        super.layout()
        
        guard let item = item as? MessageSharedRowItem else {
            return
        }
        
        let leftOffset: CGFloat = 34 + 10 + item.viewType.innerInset.left
        
        viewCountView.setFrameOrigin(NSMakePoint(item.blockWidth - viewCountView.frame.width - item.viewType.innerInset.right, 5))

        
        titleView.setFrameOrigin(NSMakePoint(leftOffset, 7))
        dateView.setFrameOrigin(NSMakePoint(leftOffset, containerView.frame.height - dateView.frame.height - 7))

        imageView.centerY(x: item.viewType.innerInset.left)
        
        if let haloView = haloView {
            haloView.setFrameOrigin(NSMakePoint(imageView.frame.minX - 3, imageView.frame.minY - 3))
        }
        
        var point = NSMakePoint(item.blockWidth - item.viewType.innerInset.right, containerView.frame.height - 5)
        
        let controls = [self.sharesCountView, self.likesCountView].compactMap { $0 }
        
        for control in controls {
            point.x -= control.frame.width
            control.setFrameOrigin(NSMakePoint(point.x, point.y - control.frame.height))
            point.x -= 4
        }
    }
    
    override var backdorColor: NSColor {
        return isSelect ? theme.colors.accentSelect : theme.colors.background
    }
    
    override func updateColors() {
        super.updateColors()
        if let item = item as? GeneralRowItem {
            self.background = item.viewType.rowBackground
            let highlighted = isSelect ? self.backdorColor : theme.colors.grayHighlight
            titleView.backgroundColor = containerView.controlState == .Highlight && !isSelect ? .clear : self.backdorColor
            dateView.backgroundColor = containerView.controlState == .Highlight && !isSelect ? .clear : self.backdorColor
            containerView.set(background: self.backdorColor, for: .Normal)
            containerView.set(background: highlighted, for: .Highlight)
        }
    }
    
    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        
        guard let item = item as? MessageSharedRowItem else {
            return
        }
        
        if let shares = item.sharesCountLayout {
            let current: CounterView
            if let view = self.sharesCountView {
                current = view
            } else {
                current = CounterView(frame: .zero)
                self.addSubview(current)
                self.sharesCountView = current
            }
            current.update(shares, image: theme.icons.channel_stats_shares)

        } else if let view = sharesCountView {
            performSubviewRemoval(view, animated: animated)
            self.sharesCountView = nil
        }
        
        if let likes = item.likesCountLayout {
            let current: CounterView
            if let view = self.likesCountView {
                current = view
            } else {
                current = CounterView(frame: .zero)
                self.addSubview(current)
                self.likesCountView = current
            }
            current.update(likes, image: theme.icons.channel_stats_likes)

        } else if let view = likesCountView {
            performSubviewRemoval(view, animated: animated)
            self.likesCountView = nil
        }
        
        
        dateView.update(item.dateLayout)
        titleView.update(item.titleLayout)
        viewCountView.update(item.viewsCountLayout)
        
        switch item.forward {
        case let .message(message):
            imageView.setPeer(account: item.context.account, peer: message._asMessage().effectiveAuthor, message: message._asMessage())
            if let view = self.haloView {
                performSubviewRemoval(view, animated: animated)
                self.haloView = nil
            }
        case let .story(peer, story):
            imageView.setPeer(account: item.context.account, peer: peer._asPeer())
            let current: AvatarStoryIndicatorComponent.IndicatorView
            if let view = self.haloView {
                current = view
            } else {
                current = AvatarStoryIndicatorComponent.IndicatorView(frame: NSMakeSize(30, 30).bounds)
                self.addSubview(current)
                self.haloView = current
            }
            let component = AvatarStoryIndicatorComponent(stats: .init(totalCount: 1, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: story.isLiveStream), presentation: theme)
            current.update(component: component, availableSize: NSMakeSize(30, 30), transition: .immediate)
        }
    }
    
    deinit {
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
