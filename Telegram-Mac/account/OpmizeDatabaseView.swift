import Cocoa
import Localization
import TGUIKit

class OpmizeDatabaseView: Control {
    private static let columnWidth: CGFloat = 380
    private static let iconSize: CGFloat = 84
    private static let cardHeight: CGFloat = 76
    private static let cardInset: CGFloat = 16
    private static let cardTextInset: CGFloat = 52
    private static let percentWidth: CGFloat = 44

    private let glow = CAGradientLayer()
    private let iconView = NSImageView()
    private let titleView = TextView()
    private let messageView = TextView()
    private let card: LiquidGlassView
    private let spinner = ProgressIndicator(frame: NSMakeRect(0, 0, 20, 20))
    private let statusView = TextView()
    private let percentView = TextView()
    private let progressView = LinearProgressControl(progressHeight: 4)
    private let titleLayout: TextViewLayout
    private let messageLayout: TextViewLayout
    private let statusLayout: TextViewLayout
    private var percentLayout: TextViewLayout?
    private(set) var isDismissing = false

    required init(frame frameRect: NSRect) {
        let colors = theme.colors
        let appearance: LiquidGlassAppearance = colors.isDark ? .forceDark : .forceLight
        self.card = LiquidGlassView(frame: .zero, cornerRadius: 18, hasShadow: false, hasBorder: true, tintAlpha: 0.12, forceAppearance: appearance)

        let textWidth = OpmizeDatabaseView.columnWidth - 24
        self.titleLayout = TextViewLayout(.initialize(string: strings().telegramUpgradeDatabaseTitle, color: colors.text, font: .bold(20)), alignment: .center)
        self.titleLayout.measure(width: textWidth)
        self.messageLayout = TextViewLayout(.initialize(string: strings().telegramUpgradeDatabaseText, color: colors.grayText, font: .normal(13)), alignment: .center)
        self.messageLayout.measure(width: textWidth)
        self.statusLayout = TextViewLayout(.initialize(string: strings().opmizeDatabaseViewKeepOpen, color: colors.text, font: .medium(13)), maximumNumberOfLines: 2)
        self.statusLayout.measure(width: OpmizeDatabaseView.columnWidth - OpmizeDatabaseView.cardTextInset - OpmizeDatabaseView.cardInset)

        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
        backgroundColor = colors.background

        if #available(macOS 10.14, *) {
            glow.type = .radial
            glow.colors = [colors.accent.withAlphaComponent(colors.isDark ? 0.32 : 0.2).cgColor, colors.accent.withAlphaComponent(0).cgColor]
            glow.startPoint = NSMakePoint(0.5, 0.5)
            glow.endPoint = NSMakePoint(1, 1)
            layer?.addSublayer(glow)
        }

        iconView.image = NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        for textView in [titleView, messageView, statusView, percentView] {
            textView.userInteractionEnabled = false
            textView.isSelectable = false
        }
        titleView.update(titleLayout)
        messageView.update(messageLayout)
        statusView.update(statusLayout)
        addSubview(titleView)
        addSubview(messageView)

        addSubview(card)
        spinner.progressColor = colors.grayText
        card.addSubview(spinner)
        card.addSubview(statusView)
        card.addSubview(percentView)
        progressView.style = ControlStyle(foregroundColor: colors.accent, backgroundColor: .clear, highlightColor: .clear)
        progressView.containerBackground = colors.grayText.withAlphaComponent(0.2)
        progressView.roundCorners = true
        progressView.userInteractionEnabled = false
        card.addSubview(progressView)

        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityLabel(strings().telegramUpgradeDatabaseTitle)

        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 0.55
            pulse.toValue = 1.0
            pulse.duration = 1.6
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            glow.add(pulse, forKey: "pulse")
        }

        setProgress(0)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setProgress(_ progress: Float) {
        let value = min(1, max(0, progress))
        progressView.set(progress: CGFloat(value), animated: value > 0, duration: 0.3, timingFunction: .easeOut)
        let percent = Int((value * 100).rounded())
        if percent > 0 {
            let layout = TextViewLayout(.initialize(string: "\(percent)%", color: theme.colors.grayText, font: .code(12)), maximumNumberOfLines: 1, alignment: .right)
            layout.measure(width: OpmizeDatabaseView.percentWidth)
            percentLayout = layout
            percentView.update(layout)
            percentView.isHidden = false
        } else {
            percentLayout = nil
            percentView.isHidden = true
        }
        setAccessibilityValue(percent > 0 ? "\(percent)%" : nil)
        needsLayout = true
    }

    func dismiss() {
        if isDismissing {
            return
        }
        isDismissing = true
        setProgress(1)
        guard window != nil, let layer = self.layer else {
            removeFromSuperview()
            return
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.removeFromSuperview()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else {
                return
            }
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                self?.removeFromSuperview()
            }
            let timing = CAMediaTimingFunction(name: .easeIn)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1.0
            fade.toValue = 0.0
            fade.duration = 0.35
            fade.timingFunction = timing
            fade.fillMode = .forwards
            fade.isRemovedOnCompletion = false
            layer.add(fade, forKey: "dismiss")
            if !reduceMotion {
                let center = NSMakePoint(self.bounds.midX, self.bounds.midY)
                var transform = CATransform3DMakeTranslation(center.x, center.y, 0)
                transform = CATransform3DScale(transform, 1.06, 1.06, 1)
                transform = CATransform3DTranslate(transform, -center.x, -center.y - 10, 0)
                let lift = CABasicAnimation(keyPath: "sublayerTransform")
                lift.fromValue = CATransform3DIdentity
                lift.toValue = transform
                lift.duration = 0.35
                lift.timingFunction = timing
                lift.fillMode = .forwards
                lift.isRemovedOnCompletion = false
                layer.add(lift, forKey: "lift")
            }
            CATransaction.commit()
        }
    }

    override func layout() {
        super.layout()
        let width = frame.width
        let columnWidth = min(OpmizeDatabaseView.columnWidth, width - 32)
        let total = OpmizeDatabaseView.iconSize + 16 + titleLayout.layoutSize.height + 6 + messageLayout.layoutSize.height + 24 + OpmizeDatabaseView.cardHeight
        var y = max(24, floor((frame.height - total) / 2))

        let iconFrame = NSMakeRect(floor((width - OpmizeDatabaseView.iconSize) / 2), y, OpmizeDatabaseView.iconSize, OpmizeDatabaseView.iconSize)
        iconView.frame = iconFrame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.frame = NSMakeRect(iconFrame.midX - 170, iconFrame.midY - 170, 340, 340)
        CATransaction.commit()
        y += OpmizeDatabaseView.iconSize + 16

        titleView.frame = NSMakeRect(floor((width - titleLayout.layoutSize.width) / 2), y, titleLayout.layoutSize.width, titleLayout.layoutSize.height)
        y += titleLayout.layoutSize.height + 6
        messageView.frame = NSMakeRect(floor((width - messageLayout.layoutSize.width) / 2), y, messageLayout.layoutSize.width, messageLayout.layoutSize.height)
        y += messageLayout.layoutSize.height + 24

        card.frame = NSMakeRect(floor((width - columnWidth) / 2), y, columnWidth, OpmizeDatabaseView.cardHeight)
        let cardSize = card.frame.size
        spinner.frame = NSMakeRect(OpmizeDatabaseView.cardInset + 2, floor((cardSize.height - 20) / 2), 20, 20)
        let statusSize = statusLayout.layoutSize
        let blockHeight = statusSize.height + 12 + 4
        let top = floor((cardSize.height - blockHeight) / 2)
        statusView.frame = NSMakeRect(OpmizeDatabaseView.cardTextInset, top, statusSize.width, statusSize.height)
        let barY = top + statusSize.height + 12
        let percentSpace: CGFloat = percentLayout == nil ? 0 : OpmizeDatabaseView.percentWidth + 8
        progressView.frame = NSMakeRect(OpmizeDatabaseView.cardTextInset, barY, cardSize.width - OpmizeDatabaseView.cardTextInset - OpmizeDatabaseView.cardInset - percentSpace, 4)
        if let percentLayout {
            let size = percentLayout.layoutSize
            percentView.frame = NSMakeRect(cardSize.width - OpmizeDatabaseView.cardInset - size.width, floor(barY + 2 - size.height / 2), size.width, size.height)
        }
    }
}
