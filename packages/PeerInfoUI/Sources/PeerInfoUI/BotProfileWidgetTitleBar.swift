import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import AvatarUI
import PremiumStatusUI

final class BotProfileWidgetActionBar: View {
    private let backing = VisualEffect()
    private let button = TextButton()
    private var phase: BotProfileWidgetPhase?
    var perform: ((BotProfileWidgetPhase) -> Void)?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear
        addSubview(backing)
        button.autoSizeToFit = false
        button.scaleOnClick = true
        button.layer?.cornerRadius = BotProfileWidgetPolicy.actionButtonHeight / 2
        button.set(background: .clear, for: .Normal)
        button.setGlassEffect(tintColor: theme.colors.accent, interactive: false)
        button.set(handler: { [weak self] _ in
            guard let self, let phase = self.phase else {
                return
            }
            self.perform?(phase)
        }, for: .Click)
        addSubview(button)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(phase: BotProfileWidgetPhase?) {
        self.phase = phase
        backing.bgColor = theme.colors.background.withAlphaComponent(0.6)
        button.isHidden = phase == nil
        button.set(font: .medium(.text), for: .Normal)
        button.set(color: theme.colors.underSelectedColor, for: .Normal)
        if button.glassTintColor != theme.colors.accent {
            button.glassTintColor = theme.colors.accent
        }
        if let phase {
            let title = BotProfileWidgetPolicy.actionTitle(phase)
            button.set(text: title, for: .Normal)
            button.setAccessibilityLabel(title)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        backing.frame = bounds
        button.frame = BotProfileWidgetPolicy.actionButtonFrame(in: bounds.size)
    }
}

final class BotProfileWidgetTitleBar: BarView {
    static let pillHeight: CGFloat = 40
    private static let contentPadding: CGFloat = 4
    private static let avatarSize: CGFloat = 32
    private static let avatarTextSpacing: CGFloat = 8
    private static let textRightPadding: CGFloat = 14
    static let backSpacing: CGFloat = 10

    private let pill = Control()
    private let glass = LiquidGlassView(frame: .zero, cornerRadius: BotProfileWidgetTitleBar.pillHeight / 2, hasShadow: true, hasBorder: true, tintAlpha: 0.4)
    private let avatar = AvatarControl(font: .avatar(12))
    private let titleView = TextView()
    private let statusView = TextView()
    private var title: NSAttributedString?
    private var status: NSAttributedString?
    private var statusControl: PremiumStatusControl?

    var openChat: (() -> Void)?
    var horizontalLimits: (() -> (minX: CGFloat, maxX: CGFloat))?

    override init(_ width: CGFloat = 20, controller: ViewController) {
        super.init(width, controller: controller)
        isEventLess = true
        pill.layer?.masksToBounds = false
        pill.scaleOnClick = true
        pill.addSubview(glass)
        avatar.setFrameSize(NSMakeSize(BotProfileWidgetTitleBar.avatarSize, BotProfileWidgetTitleBar.avatarSize))
        avatar.userInteractionEnabled = false
        pill.addSubview(avatar)
        for view in [titleView, statusView] {
            view.userInteractionEnabled = false
            view.isSelectable = false
            view.disableBackgroundDrawing = true
            pill.addSubview(view)
        }
        addSubview(pill)
        pill.set(handler: { [weak self] _ in
            self?.openChat?()
        }, for: .Click)
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(peerView: PeerView, context: any AccountContextProtocol) {
        guard let peer = peerViewMainPeer(peerView) else {
            return
        }
        avatar.setPeer(account: context.account, peer: peer)
        let control = PremiumStatusControl.control(peer, account: context.account, inlinePacksContext: context.inlinePacksContext, left: false, isSelected: false, cached: statusControl, animated: false)
        if let control {
            if control.superview !== pill {
                pill.addSubview(control)
            }
        } else {
            statusControl?.removeFromSuperview()
        }
        statusControl = control
        let result = stringStatus(for: peerView, context: context)
        let title = NSMutableAttributedString(attributedString: result.title)
        title.addAttribute(.font, value: NSFont.medium(.text), range: title.range)
        title.addAttribute(.foregroundColor, value: theme.colors.text, range: title.range)
        let status: NSMutableAttributedString
        if let username = peer.addressName, !username.isEmpty {
            status = NSMutableAttributedString(string: "@" + username)
        } else {
            status = NSMutableAttributedString(attributedString: result.status)
        }
        status.addAttribute(.font, value: NSFont.normal(.small), range: status.range)
        status.addAttribute(.foregroundColor, value: theme.colors.grayText, range: status.range)
        self.title = title
        self.status = status.length > 0 ? status : nil
        pill.setAccessibilityLabel(title.string)
        needsLayout = true
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        glass.updateLocalizationAndTheme(theme: theme)
    }

    override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        let textLeft = BotProfileWidgetTitleBar.contentPadding + BotProfileWidgetTitleBar.avatarSize + BotProfileWidgetTitleBar.avatarTextSpacing
        let limits = horizontalLimits?() ?? (minX: 0, maxX: size.width)
        let maxPill = max(BotProfileWidgetTitleBar.pillHeight, limits.maxX - limits.minX)
        let maxText = max(0, maxPill - textLeft - BotProfileWidgetTitleBar.textRightPadding)
        let titleLayout = title.map { TextViewLayout($0, maximumNumberOfLines: 1, truncationType: .end) }
        let statusLayout = status.map { TextViewLayout($0, maximumNumberOfLines: 1, truncationType: .end) }
        let badgeWidth = statusControl.map { $0.frame.width + 4 } ?? 0
        titleLayout?.measure(width: max(0, maxText - badgeWidth))
        statusLayout?.measure(width: maxText)
        titleView.update(titleLayout)
        statusView.update(statusLayout)
        let textWidth = max((titleLayout?.layoutSize.width ?? 0) + badgeWidth, statusLayout?.layoutSize.width ?? 0)
        let width = min(maxPill, ceil(textLeft + textWidth + BotProfileWidgetTitleBar.textRightPadding))
        let pillHeight = BotProfileWidgetTitleBar.pillHeight
        let pillFrame = NSMakeRect(floor(limits.minX), floor((size.height - pillHeight) / 2), width, pillHeight)
        transition.updateFrame(view: pill, frame: pillFrame)
        transition.updateFrame(view: glass, frame: pill.bounds.size.bounds)
        glass.updateLayout(size: pillFrame.size, transition: transition)
        transition.updateFrame(view: avatar, frame: NSMakeRect(BotProfileWidgetTitleBar.contentPadding, floor((pillHeight - BotProfileWidgetTitleBar.avatarSize) / 2), BotProfileWidgetTitleBar.avatarSize, BotProfileWidgetTitleBar.avatarSize))
        let titleHeight = titleLayout?.layoutSize.height ?? 0
        let statusHeight = statusLayout?.layoutSize.height ?? 0
        let top = floor((pillHeight - titleHeight - statusHeight) / 2)
        transition.updateFrame(view: titleView, frame: NSMakeRect(textLeft, top, titleLayout?.layoutSize.width ?? 0, titleHeight))
        if let statusControl {
            transition.updateFrame(view: statusControl, frame: NSMakeRect(textLeft + (titleLayout?.layoutSize.width ?? 0) + 2, top + 1, statusControl.frame.width, statusControl.frame.height))
        }
        transition.updateFrame(view: statusView, frame: NSMakeRect(textLeft, top + titleHeight, statusLayout?.layoutSize.width ?? 0, statusHeight))
    }
}
