import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import Localization
import AvatarUI
import ColorPalette

struct NewsPostFeedbackPanelId: Hashable {
    let post: String
}

final class NewsPostFeedbackRowItem: TableRowItem {
    static let padding: CGFloat = 12
    static let spacing: CGFloat = 8
    static let headerHeight: CGFloat = 20
    static let choiceHeight: CGFloat = 36
    static let choiceIconSize: CGFloat = 24
    static let choiceTextInset: CGFloat = 12 + 24 + 10
    static let checkSize: CGFloat = 26
    static let cornerRadius: CGFloat = 18

    static let choices: [NewsPostFeedbackChoice] = [.hideChannel, .fewerLikeThis]

    let context: any AccountContextProtocol
    let post: NewsPost
    let phase: NewsPostFeedbackPhase
    let fading: Bool
    let appearTime: Double?
    let undo: () -> Void
    let choose: (NewsPostFeedbackChoice) -> Void
    let titleLayout: TextViewLayout
    let choiceLayouts: [TextViewLayout]
    let confirmationLayout: TextViewLayout

    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, post: NewsPost, phase: NewsPostFeedbackPhase, fading: Bool, appearTime: Double?, undo: @escaping () -> Void, choose: @escaping (NewsPostFeedbackChoice) -> Void) {
        self.context = context
        self.post = post
        self.phase = phase
        self.fading = fading
        self.appearTime = appearTime
        self.undo = undo
        self.choose = choose

        let channelTitle = post.peer.displayTitle
        self.titleLayout = TextViewLayout(.initialize(string: strings().newsPostFeedbackRowItemPostHidden, color: theme.colors.text, font: .medium(.text)), maximumNumberOfLines: 1)
        self.choiceLayouts = NewsPostFeedbackRowItem.choices.map { choice in
            let title: String
            switch choice {
            case .hideChannel:
                title = strings().newsPostFeedbackRowItemHideChannel(channelTitle)
            case .fewerLikeThis:
                title = strings().newsPostFeedbackRowItemHideSimilar
            }
            return TextViewLayout(.initialize(string: title, color: theme.colors.text, font: .normal(.text)), maximumNumberOfLines: 1)
        }
        let confirmation: String
        switch phase {
        case .asking:
            confirmation = ""
        case .done(.hideChannel):
            confirmation = strings().newsPostFeedbackRowItemChannelHidden(channelTitle)
        case .done(.fewerLikeThis):
            confirmation = strings().newsPostFeedbackRowItemFewerSimilar
        }
        self.confirmationLayout = TextViewLayout(.initialize(string: confirmation, color: theme.colors.text.withAlphaComponent(0.8), font: .medium(.text)), maximumNumberOfLines: 2, alignment: .center)
        super.init(initialSize, stableId: stableId)
    }

    var cardWidth: CGFloat {
        let insets = NewsPostRowView.blockInsets
        return max(1, width - insets.left - insets.right)
    }

    var cardHeight: CGFloat {
        let count = CGFloat(NewsPostFeedbackRowItem.choices.count)
        return NewsPostFeedbackRowItem.padding * 2 + NewsPostFeedbackRowItem.headerHeight + count * (NewsPostFeedbackRowItem.choiceHeight + NewsPostFeedbackRowItem.spacing)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        let cardWidth = self.cardWidth
        let undoWidth: CGFloat = 60
        titleLayout.measure(width: max(1, cardWidth - NewsPostFeedbackRowItem.padding * 2 - 18 - NewsPostFeedbackRowItem.spacing * 2 - undoWidth))
        for layout in choiceLayouts {
            layout.measure(width: max(1, cardWidth - NewsPostFeedbackRowItem.padding * 2 - NewsPostFeedbackRowItem.choiceTextInset - 12))
        }
        confirmationLayout.measure(width: max(1, cardWidth - 40))
        return true
    }

    override var height: CGFloat {
        let insets = NewsPostRowView.blockInsets
        return insets.top + cardHeight + insets.bottom
    }

    override var instantlyResize: Bool {
        return true
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func viewClass() -> AnyClass {
        return NewsPostFeedbackRowView.self
    }

    override var accessibilityLabel: String? {
        switch phase {
        case .asking:
            return TGUIKitAccessibility.spokenText(titleLayout.attributedString)
        case .done:
            return TGUIKitAccessibility.spokenText(confirmationLayout.attributedString)
        }
    }
}

private final class NewsFeedbackChoiceView: Control {
    let textView = TextView()
    let iconView = ImageView()
    let avatarView = AvatarControl(font: .avatar(9))

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        textView.userInteractionEnabled = false
        textView.isSelectable = false
        iconView.isEventLess = true
        iconView.isAccessibilityDecorative = true
        avatarView.userInteractionEnabled = false
        avatarView.setFrameSize(NSMakeSize(22, 22))
        addSubview(iconView)
        addSubview(avatarView)
        addSubview(textView)
        layer?.cornerRadius = 10
        scaleOnClick = true
        set(handler: { [weak self] _ in
            self?.updateBackground()
        }, for: .Normal)
        set(handler: { [weak self] _ in
            self?.updateBackground()
        }, for: .Hover)
        set(handler: { [weak self] _ in
            self?.updateBackground()
        }, for: .Highlight)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateBackground() {
        let alpha: CGFloat
        switch controlState {
        case .Highlight:
            alpha = 0.12
        case .Hover:
            alpha = 0.08
        default:
            alpha = 0.045
        }
        backgroundColor = theme.colors.text.withAlphaComponent(alpha)
    }

    override func layout() {
        super.layout()
        let iconRect = NSMakeRect(12, floorToScreenPixels(backingScaleFactor, (frame.height - NewsPostFeedbackRowItem.choiceIconSize) / 2), NewsPostFeedbackRowItem.choiceIconSize, NewsPostFeedbackRowItem.choiceIconSize)
        iconView.frame = iconRect
        avatarView.setFrameOrigin(NSMakePoint(iconRect.midX - avatarView.frame.width / 2, iconRect.midY - avatarView.frame.height / 2))
        textView.setFrameOrigin(NSMakePoint(NewsPostFeedbackRowItem.choiceTextInset, floorToScreenPixels(backingScaleFactor, (frame.height - textView.frame.height) / 2)))
    }
}

private final class NewsFeedbackCheckView: View {
    private let circleLayer = SimpleShapeLayer()
    private let checkLayer = SimpleShapeLayer()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
        layer?.addSublayer(circleLayer)
        layer?.addSublayer(checkLayer)
        checkLayer.fillColor = nil
        checkLayer.strokeColor = NSColor.white.cgColor
        checkLayer.lineWidth = 2.2
        checkLayer.lineCap = .round
        checkLayer.lineJoin = .round
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(color: NSColor) {
        let size = frame.size
        circleLayer.frame = size.bounds
        checkLayer.frame = size.bounds
        circleLayer.path = CGPath(ellipseIn: size.bounds, transform: nil)
        circleLayer.fillColor = color.cgColor
        let path = CGMutablePath()
        path.move(to: NSMakePoint(size.width * 0.29, size.height * 0.52))
        path.addLine(to: NSMakePoint(size.width * 0.44, size.height * 0.67))
        path.addLine(to: NSMakePoint(size.width * 0.72, size.height * 0.36))
        checkLayer.path = path
    }
}

final class NewsPostFeedbackRowView: TableRowView {
    private let cardView = View()
    private let askingView = View()
    private let doneView = View()
    private let headerIconView = ImageView()
    private let titleView = TextView()
    private let undoButton = TextButton()
    private var choiceViews: [NewsFeedbackChoiceView] = []
    private let checkView = NewsFeedbackCheckView(frame: NSMakeRect(0, 0, NewsPostFeedbackRowItem.checkSize, NewsPostFeedbackRowItem.checkSize))
    private let confirmationView = TextView()
    private var shownStableId: AnyHashable?
    private var shownPhase: NewsPostFeedbackPhase?
    private var isFadedOut = false

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(cardView)
        cardView.addSubview(askingView)
        cardView.addSubview(doneView)

        if #available(macOS 10.15, *) {
            cardView.layer?.cornerCurve = .continuous
        }
        cardView.layer?.cornerRadius = NewsPostFeedbackRowItem.cornerRadius

        headerIconView.isEventLess = true
        headerIconView.isAccessibilityDecorative = true
        titleView.userInteractionEnabled = false
        titleView.isSelectable = false
        confirmationView.userInteractionEnabled = false
        confirmationView.isSelectable = false

        undoButton.autohighlight = false
        undoButton.scaleOnClick = true
        undoButton.set(handler: { [weak self] _ in
            (self?.item as? NewsPostFeedbackRowItem)?.undo()
        }, for: .Click)

        askingView.addSubview(headerIconView)
        askingView.addSubview(titleView)
        askingView.addSubview(undoButton)

        doneView.isEventLess = true
        doneView.addSubview(checkView)
        doneView.addSubview(confirmationView)

        for choice in NewsPostFeedbackRowItem.choices {
            let view = NewsFeedbackChoiceView(frame: .zero)
            view.set(handler: { [weak self] _ in
                guard let item = self?.item as? NewsPostFeedbackRowItem, case .asking = item.phase, !item.fading else {
                    return
                }
                item.choose(choice)
            }, for: .Click)
            askingView.addSubview(view)
            choiceViews.append(view)
        }
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func updateColors() {
        super.updateColors()
        cardView.backgroundColor = theme.colors.grayBackground
        headerIconView.image = NSImage(named: "menu_eye_slash")?.precomposed(theme.colors.grayIcon)
        headerIconView.sizeToFit()
        undoButton.set(font: .medium(.text), for: .Normal)
        undoButton.set(color: theme.colors.accent, for: .Normal)
        undoButton.set(text: strings().chatUndoManagerUndo, for: .Normal)
        _ = undoButton.sizeToFit(NSMakeSize(16, 16))
        for (index, view) in choiceViews.enumerated() {
            view.updateBackground()
            switch NewsPostFeedbackRowItem.choices[index] {
            case .hideChannel:
                view.iconView.isHidden = true
                view.avatarView.isHidden = false
            case .fewerLikeThis:
                view.iconView.isHidden = false
                view.avatarView.isHidden = true
                view.iconView.image = theme.icons.msg_emoji_dislike
            }
        }
        checkView.update(color: theme.colors.greenUI)
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        let sameItem = shownStableId == item.stableId
        if !sameItem {
            shownStableId = item.stableId
            shownPhase = nil
            isFadedOut = false
            cardView.layer?.removeAllAnimations()
            askingView.layer?.removeAllAnimations()
            doneView.layer?.removeAllAnimations()
            checkView.layer?.removeAllAnimations()
            cardView.layer?.opacity = 1
        }
        super.set(item: item, animated: animated)

        guard let item = item as? NewsPostFeedbackRowItem else {
            return
        }

        titleView.update(item.titleLayout)
        confirmationView.update(item.confirmationLayout)
        for (index, view) in choiceViews.enumerated() {
            view.textView.update(item.choiceLayouts[index])
            view.setAccessibilityLabel(TGUIKitAccessibility.spokenText(item.choiceLayouts[index].attributedString))
            if case .hideChannel = NewsPostFeedbackRowItem.choices[index] {
                view.avatarView.setPeer(account: item.context.account, peer: item.post.peer)
            }
        }
        updateColors()
        layoutCard()

        let previousPhase = shownPhase
        shownPhase = item.phase
        let isDone: Bool
        if case .done = item.phase {
            isDone = true
        } else {
            isDone = false
        }
        if previousPhase == .asking, isDone {
            playDone()
        } else if previousPhase == nil {
            askingView.layer?.opacity = isDone ? 0 : 1
            askingView.isHidden = isDone
            doneView.layer?.opacity = isDone ? 1 : 0
        }
        if previousPhase == nil, NewsFeedbackTiming.playsAppear(appearTime: item.appearTime, now: CACurrentMediaTime()), let appearTime = item.appearTime {
            playAppear(appearTime: appearTime)
        }
        updateFading(item.fading, animated: previousPhase != nil)
        needsLayout = true
    }

    private func playAppear(appearTime: Double) {
        guard let layer = cardView.layer else {
            return
        }
        let now = CACurrentMediaTime()
        let beginTime = now + max(0, appearTime + NewsFeedbackTiming.appearDelay - now)
        layer.add(newsSpring("opacity", from: 0, to: 1, beginTime: beginTime, response: 0.5, bounce: 0.3), forKey: "newsFeedbackAppearOpacity")
        let from = newsCenteredTransform(CATransform3DMakeScale(0.94, 0.94, 1), size: cardView.frame.size)
        layer.add(newsSpring("transform", from: NSValue(caTransform3D: from), to: NSValue(caTransform3D: CATransform3DIdentity), beginTime: beginTime, response: 0.5, bounce: 0.3), forKey: "newsFeedbackAppearScale")
    }

    private func playDone() {
        let now = CACurrentMediaTime()
        askingView.isHidden = false
        askingView.layer?.opacity = 0
        askingView.layer?.add(newsSpring("opacity", from: 1, to: 0, beginTime: now, response: 0.4), forKey: "newsFeedbackDoneOut")
        doneView.layer?.opacity = 1
        doneView.layer?.add(newsSpring("opacity", from: 0, to: 1, beginTime: now, response: 0.4), forKey: "newsFeedbackDoneIn")
        let from = newsCenteredTransform(CATransform3DMakeScale(0.92, 0.92, 1), size: doneView.frame.size)
        doneView.layer?.add(newsSpring("transform", from: NSValue(caTransform3D: from), to: NSValue(caTransform3D: CATransform3DIdentity), beginTime: now, response: 0.4), forKey: "newsFeedbackDoneScale")
        let pop = newsCenteredTransform(CATransform3DMakeScale(0.7, 0.7, 1), size: checkView.frame.size)
        checkView.layer?.add(newsSpring("transform", from: NSValue(caTransform3D: pop), to: NSValue(caTransform3D: CATransform3DIdentity), beginTime: now, response: 0.5, bounce: 0.35), forKey: "newsFeedbackDonePop")
    }

    private func updateFading(_ fading: Bool, animated: Bool) {
        guard fading != isFadedOut, let layer = cardView.layer else {
            return
        }
        isFadedOut = fading
        if fading && animated {
            let from = CGFloat(layer.presentation()?.opacity ?? layer.opacity)
            layer.removeAnimation(forKey: "newsFeedbackAppearOpacity")
            layer.removeAnimation(forKey: "newsFeedbackAppearScale")
            layer.opacity = 0
            layer.animateAlpha(from: from, to: 0, duration: NewsFeedbackTiming.fadeOut, timingFunction: .easeOut)
        } else {
            layer.opacity = fading ? 0 : 1
        }
    }

    private func layoutCard() {
        guard let item = item as? NewsPostFeedbackRowItem else {
            return
        }
        let insets = NewsPostRowView.blockInsets
        let cardSize = NSMakeSize(item.cardWidth, item.cardHeight)
        cardView.frame = NSMakeRect(insets.left, insets.top, cardSize.width, cardSize.height)
        askingView.frame = cardSize.bounds
        doneView.frame = cardSize.bounds

        let padding = NewsPostFeedbackRowItem.padding
        let spacing = NewsPostFeedbackRowItem.spacing
        let headerHeight = NewsPostFeedbackRowItem.headerHeight
        headerIconView.setFrameOrigin(NSMakePoint(padding + 4, padding + floorToScreenPixels(backingScaleFactor, (headerHeight - headerIconView.frame.height) / 2)))
        titleView.setFrameOrigin(NSMakePoint(headerIconView.frame.maxX + spacing, padding + floorToScreenPixels(backingScaleFactor, (headerHeight - titleView.frame.height) / 2)))
        undoButton.setFrameOrigin(NSMakePoint(cardSize.width - padding - undoButton.frame.width + 4, padding + floorToScreenPixels(backingScaleFactor, (headerHeight - undoButton.frame.height) / 2)))

        var y = padding + headerHeight + spacing
        for view in choiceViews {
            view.frame = NSMakeRect(padding, y, cardSize.width - padding * 2, NewsPostFeedbackRowItem.choiceHeight)
            y += NewsPostFeedbackRowItem.choiceHeight + spacing
        }

        let blockHeight = checkView.frame.height + spacing + confirmationView.frame.height
        let blockY = floorToScreenPixels(backingScaleFactor, (cardSize.height - blockHeight) / 2)
        checkView.setFrameOrigin(NSMakePoint(floorToScreenPixels(backingScaleFactor, (cardSize.width - checkView.frame.width) / 2), blockY))
        confirmationView.setFrameOrigin(NSMakePoint(floorToScreenPixels(backingScaleFactor, (cardSize.width - confirmationView.frame.width) / 2), checkView.frame.maxY + spacing))
    }

    override func layout() {
        super.layout()
        layoutCard()
    }
}
