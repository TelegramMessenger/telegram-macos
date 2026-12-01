import Foundation
import DateUtils
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import Cocoa
import TelegramContext
import TelegramUtils
import TelegramTheme
import GeneralRows
import AvatarUI
import PremiumStatusUI
import MessageTextUtils
import Localization
final class PersonalChannelRowItem: GeneralRowItem {
    let headerTitle: String
    let headerSubscribers: String?
    let titleLayout: TextViewLayout
    let textLayout: TextViewLayout
    let dateLayout: TextViewLayout?
    let context: any AccountContextProtocol
    let peer: EnginePeer
    let message: EngineMessage?
    let isLoading: Bool
    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, item: UserInfoPersonalChannel, viewType: GeneralViewType, action:@escaping()->Void) {
        self.context = context
        self.peer = item.peer
        self.headerTitle = strings().peerInfoPersonalChannelTitle.uppercased()
        self.headerSubscribers = item.subscribers.map {
            strings().peerStatusSubscribersOther(Int($0)).replacingOccurrences(of: "\($0)", with: $0.formattedWithSeparator)
        }
        self.titleLayout = .init(.initialize(string: item.peer._asPeer().displayTitle, color: theme.colors.text, font: .medium(.text)), maximumNumberOfLines: 1)
        let text = chatListText(account: context.account, for: item.message?._asMessage())
        self.textLayout = .init(text, maximumNumberOfLines: 2)
        self.message = item.message
        self.isLoading = item.isLoading
        if let message = item.message {
            var time:TimeInterval = TimeInterval(message.timestamp)
            time -= context.timeDifference
            self.dateLayout = .init(.initialize(string: DateUtils.string(forMessageListDate: Int32(time)), color: theme.colors.grayText, font: .normal(.short)), maximumNumberOfLines: 1)
            self.dateLayout?.measure(width: .greatestFiniteMagnitude)
        } else {
            self.dateLayout = nil
        }
        super.init(initialSize, height: 98, stableId: stableId, viewType: viewType, action: action,
                   inset: NSEdgeInsets(top: 29), customTheme: .init(cardLayout: PeerInfoCardAppearance.cardLayout))
    }

    override func viewClass() -> AnyClass {
        return PersonalChannelRowView.self
    }
    
    override var accessibilityLabel: String? {
        return peer._asPeer().displayTitle
    }
    
    override var accessibilityValue: String? {
        let parts = [TGUIKitAccessibility.spokenText(textLayout.attributedString), dateLayout.map(\.attributedString).map(TGUIKitAccessibility.spokenText) ?? ""].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
    
    override var accessibilityRole: NSAccessibility.Role? {
        return .button
    }
    
    override var accessibilityIncludesChildren: Bool {
        return false
    }
    
    override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }
    
    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        
        textLayout.measure(width: blockWidth - 30 - 50)
        titleLayout.measure(width: blockWidth - 30 - 50 - (dateLayout != nil ? dateLayout!.layoutSize.width + 5 : 0))

        return true
    }
}


final class PersonalChannelRowView: GeneralContainableRowView, PeerInfoColoredRow {
    private let headerTitle = TextView()
    private let headerSubscribers = TextView()
    private var profileAppearance: PeerInfoCardAppearance?

    var profileCardContainer: GeneralRowContainerView? {
        return containerView
    }

    override var backdorColor: NSColor {
        return profileAppearance == nil ? super.backdorColor : .clear
    }

    func setProfileAppearance(_ appearance: PeerInfoCardAppearance?) {
        guard profileAppearance != appearance else { return }
        profileAppearance = appearance
        if appearance == nil {
            containerView.setBackgroundGradient(nil)
        }
        updateProfileText()
        updateColors()
        needsLayout = true
    }

    private func updateProfileText() {
        guard let item = item as? PersonalChannelRowItem else { return }
        let label = profileAppearance?.label ?? theme.colors.listGrayText

        let title = TextViewLayout(.initialize(string: item.headerTitle, color: label, font: .normal(11.5)), maximumNumberOfLines: 1)
        let subscribers = TextViewLayout(.initialize(string: item.headerSubscribers ?? "", color: label, font: .normal(.small)), maximumNumberOfLines: 1)
        subscribers.measure(width: max(1, item.blockWidth / 2 - 16))
        title.measure(width: max(1, item.blockWidth - 40 - subscribers.layoutSize.width))
        headerTitle.update(title)
        headerSubscribers.update(subscribers)

        func tinted(_ layout: TextViewLayout, color: NSColor, width: CGFloat, lines: Int32) -> TextViewLayout {
            guard let appearance = profileAppearance else { return layout }
            let copy = TextViewLayout(appearance.colorize(layout.attributedString, with: color), maximumNumberOfLines: lines)
            copy.measure(width: max(1, width))
            return copy
        }
        titleView.update(tinted(item.titleLayout, color: .white, width: item.blockWidth - 80 - (item.dateLayout?.layoutSize.width ?? 0) - 5, lines: 1))
        textView.set(text: tinted(item.textLayout, color: label, width: item.blockWidth - 80, lines: 2), context: item.context)
        if let date = item.dateLayout {
            dateView?.update(tinted(date, color: label, width: item.blockWidth / 2, lines: 1))
        }
    }
    private let avatar = AvatarControl(font: .avatar(22))
    private let titleView = TextView()
    private let textView = InteractiveTextView(frame: .zero)
    private var dateView: TextView?
    private var statusControl: PremiumStatusControl?
    private var loadingView: LoadingView?
    
    private class LoadingView : View {
        private let messageView = ShimmerView()
        private let dateLoading = ShimmerView()
        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(messageView)
            addSubview(dateLoading)
        }
        
        
        override func layout() {
            super.layout()
            
            messageView.frame = NSMakeRect(72, 32, 200, 13)
            dateLoading.frame = NSMakeRect(frame.width - 11 - 50, 10, 50, 13)
            
            messageView.layer?.cornerRadius = messageView.frame.height / 2
            dateLoading.layer?.cornerRadius = dateLoading.frame.height / 2

            messageView.update(backgroundColor: .blackTransparent, data: nil, size: messageView.frame.size, imageSize: messageView.frame.size)
            messageView.updateAbsoluteRect(messageView.bounds, within: messageView.frame.size)
            
            dateLoading.update(backgroundColor: .blackTransparent, data: nil, size: dateLoading.frame.size, imageSize: dateLoading.frame.size)
            dateLoading.updateAbsoluteRect(dateLoading.bounds, within: dateLoading.frame.size)

        }
        
        required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }
    
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        super.addBasicSubview(headerTitle, positioned: .above)
        super.addBasicSubview(headerSubscribers, positioned: .above)
        headerTitle.isEventLess = true
        headerSubscribers.isEventLess = true
        headerTitle.isAccessibilityDecorative = true
        headerSubscribers.isAccessibilityDecorative = true
        containerView.cornerRadius = 26
        avatar.setFrameSize(NSMakeSize(50, 50))
        addSubview(avatar)
        addSubview(titleView)
        addSubview(textView)
        
        titleView.userInteractionEnabled = false
        titleView.isSelectable = false
        
        textView.userInteractionEnabled = false
        textView.isEventLess = true
        
        avatar.userInteractionEnabled = false
        
        containerView.setStateChangeHandler { [weak self] in
            self?.updateColors()
        }
        
        containerView.scaleOnClick = true
        
        containerView.set(handler: { [weak self] _ in
            if let item = self?.item as? GeneralRowItem {
                item.action()
            }
        }, for: .Click)

    }
    
    override func updateColors() {
        super.updateColors()
        updateHighlightColors()
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func layout() {
        super.layout()
        guard let item = item as? PersonalChannelRowItem else { return }
        containerView.setCorners(.all)
        if headerTitle.frame.width + headerSubscribers.frame.width + 40 > containerView.frame.width {
            updateProfileText()
        }
        headerTitle.setFrameOrigin(NSPoint(x: containerView.frame.minX + item.viewType.innerInset.left, y: 4))
        headerSubscribers.setFrameOrigin(NSPoint(x: containerView.frame.maxX - item.viewType.innerInset.right - headerSubscribers.frame.width, y: 4))
        avatar.setFrameOrigin(NSMakePoint(12, 10))
        titleView.setFrameOrigin(NSMakePoint(avatar.frame.maxX + 10, 10))
        
        statusControl?.setFrameOrigin(NSMakePoint(titleView.frame.maxX + 2, titleView.frame.minY - 1))
        
        textView.setFrameOrigin(NSMakePoint(titleView.frame.minX, titleView.frame.maxY + 3))
        if let dateView {
            dateView.setFrameOrigin(NSMakePoint(containerView.frame.width - dateView.frame.width - 14, 10))
        }
        
        loadingView?.frame = containerView.bounds
    }
    
    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        
        guard let item = item as? PersonalChannelRowItem else {
            return
        }
        
        self.avatar.setPeer(account: item.context.account, peer: item.peer._asPeer())
        
        self.textView.set(text: item.textLayout, context: item.context)
        self.titleView.update(item.titleLayout)
        
        if let dateLayout = item.dateLayout {
            let current: TextView
            if let view = self.dateView {
                current = view
            } else {
                current = TextView()
                self.dateView = current
                current.userInteractionEnabled = false
                current.isSelectable = false
                addSubview(current)
                
                current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
            current.update(dateLayout)
        } else if let view = self.dateView {
            performSubviewRemoval(view, animated: animated)
            self.dateView = nil
        }
        
        if item.isLoading && item.message == nil {
            let current: LoadingView
            if let view = self.loadingView {
                current = view
            } else {
                current = LoadingView(frame: containerView.bounds)
                self.loadingView = current
                addSubview(current)
            }
        } else if let view = self.loadingView {
            performSubviewRemoval(view, animated: animated)
            self.loadingView = nil
        }
        
        let control = PremiumStatusControl.control(item.peer._asPeer(), account: item.context.account, inlinePacksContext: item.context.inlinePacksContext, left: false, isSelected: false, isBig: true, color: theme.colors.accent, cached: self.statusControl, animated: animated)
        
        if let control = control {
            self.statusControl = control
            self.addSubview(control)
        } else if let view = self.statusControl {
            performSubviewRemoval(view, animated: animated)
            self.statusControl = nil
        }
        
        updateProfileText()
        needsLayout = true
    }
}
