import Cocoa
import Localization
import TGUIKit
import GeneralRows
import TelegramTheme

extension PasscodeStrength {
    var color: NSColor {
        switch self {
        case .empty:
            return theme.colors.grayText
        case .weak:
            return theme.colors.redUI
        case .normal:
            if theme.colors.isDark {
                return NSColor(srgbRed: 1, green: 0.624, blue: 0.039, alpha: 1)
            } else {
                return NSColor(srgbRed: 1, green: 0.584, blue: 0, alpha: 1)
            }
        case .strong:
            return theme.colors.greenUI
        }
    }
}

final class PasscodeStrengthRowItem: GeneralRowItem {
    let strength: PasscodeStrength

    init(_ initialSize: NSSize, stableId: AnyHashable, strength: PasscodeStrength, viewType: GeneralViewType) {
        self.strength = strength
        super.init(initialSize, height: 30, stableId: stableId, viewType: viewType)
    }

    override func viewClass() -> AnyClass {
        return PasscodeStrengthRowView.self
    }

    override var accessibilityLabel: String? {
        return strings().passcodeStrengthTitle
    }

    override var accessibilityValue: String? {
        return strength == .empty ? nil : strength.title
    }
}

private final class PasscodeStrengthRowView: GeneralRowView {
    private static let segmentCount = 3
    private static let segmentGap: CGFloat = 6
    private static let segmentHeight: CGFloat = 4
    private static let labelSpacing: CGFloat = 12

    private let container = View()
    private var tracks: [CALayer] = []
    private var fills: [CALayer] = []
    private let label = TextView()
    private var strength: PasscodeStrength = .empty
    private var labelWidth: CGFloat = 0

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(container)
        container.layer?.masksToBounds = false
        for _ in 0 ..< PasscodeStrengthRowView.segmentCount {
            let track = CALayer()
            track.cornerRadius = PasscodeStrengthRowView.segmentHeight / 2
            track.masksToBounds = false
            let fill = CALayer()
            fill.cornerRadius = PasscodeStrengthRowView.segmentHeight / 2
            fill.anchorPoint = NSMakePoint(0, 0.5)
            fill.transform = CATransform3DMakeScale(0, 1, 1)
            fill.shadowOffset = .zero
            fill.shadowRadius = 4
            fill.shadowOpacity = 0
            track.addSublayer(fill)
            container.layer?.addSublayer(track)
            tracks.append(track)
            fills.append(fill)
        }
        label.userInteractionEnabled = false
        label.isSelectable = false
        container.addSubview(label)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor {
        return theme.colors.listBackground
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? PasscodeStrengthRowItem else {
            return
        }
        let previous = strength
        strength = item.strength
        labelWidth = [PasscodeStrength.weak, .normal, .strong].reduce(0) { width, strength in
            let layout = TextViewLayout(.initialize(string: strength.title, font: .medium(12)), maximumNumberOfLines: 1)
            layout.measure(width: .greatestFiniteMagnitude)
            return max(width, ceil(layout.layoutSize.width))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for track in tracks {
            track.backgroundColor = theme.colors.grayText.withAlphaComponent(0.18).cgColor
        }
        CATransaction.commit()
        let changed = previous != item.strength
        apply(from: previous, to: item.strength, animated: animated && changed)
        if changed && item.strength != .empty && TGUIKitAccessibility.isEnabled {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: item.strength.title, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
        needsLayout = true
    }

    private func apply(from previous: PasscodeStrength, to current: PasscodeStrength, animated: Bool) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let color = (current == .empty && previous != .empty ? previous.color : current.color).cgColor
        let now = CACurrentMediaTime()
        for (index, fill) in fills.enumerated() {
            let filled = index < current.filledSegments
            let scale: CGFloat = filled ? 1 : 0
            let fromScale = (fill.presentation()?.value(forKeyPath: "transform.scale.x") as? CGFloat) ?? (index < previous.filledSegments ? 1 : 0)
            let fromColor = fill.presentation()?.backgroundColor ?? fill.backgroundColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fill.transform = CATransform3DMakeScale(scale, 1, 1)
            fill.backgroundColor = color
            fill.shadowColor = color
            CATransaction.commit()
            guard animated else {
                fill.removeAllAnimations()
                continue
            }
            let colorAnimation = CABasicAnimation(keyPath: "backgroundColor")
            colorAnimation.fromValue = fromColor
            colorAnimation.toValue = color
            colorAnimation.duration = 0.25
            colorAnimation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fill.add(colorAnimation, forKey: "color")
            if fromScale == scale {
                fill.removeAnimation(forKey: "scale")
            } else if reduceMotion {
                fill.removeAnimation(forKey: "scale")
                if filled {
                    let fade = CABasicAnimation(keyPath: "opacity")
                    fade.fromValue = 0
                    fade.toValue = 1
                    fade.duration = 0.2
                    fill.add(fade, forKey: "fade")
                }
            } else {
                let delay = Double(filled ? index - previous.filledSegments : previous.filledSegments - 1 - index) * 0.06
                let spring = CASpringAnimation(keyPath: "transform.scale.x")
                spring.fromValue = fromScale
                spring.toValue = scale
                spring.mass = 1
                spring.stiffness = 260
                spring.damping = filled ? 28 : 34
                spring.initialVelocity = 0
                spring.duration = spring.settlingDuration
                spring.beginTime = now + max(0, delay)
                spring.fillMode = .backwards
                fill.add(spring, forKey: "scale")
            }
            if current == .strong && previous != .strong && !reduceMotion {
                let glow = CAKeyframeAnimation(keyPath: "shadowOpacity")
                glow.values = [0, 0.7, 0]
                glow.keyTimes = [0, 0.35, 1]
                glow.duration = 0.7
                glow.beginTime = now + 0.12
                fill.add(glow, forKey: "glow")
            }
        }
        updateLabel(current, animated: animated, reduceMotion: reduceMotion)
    }

    private func updateLabel(_ strength: PasscodeStrength, animated: Bool, reduceMotion: Bool) {
        let layout = TextViewLayout(.initialize(string: strength.title, color: strength.color, font: .medium(12)), maximumNumberOfLines: 1, alignment: .right)
        layout.measure(width: max(labelWidth, 1))
        if animated {
            let transition = CATransition()
            transition.duration = 0.22
            transition.timingFunction = CAMediaTimingFunction(name: .easeOut)
            if reduceMotion {
                transition.type = .fade
            } else {
                transition.type = .push
                transition.subtype = .fromTop
            }
            label.layer?.add(transition, forKey: "text")
        }
        label.update(layout)
    }

    override func layout() {
        super.layout()
        guard let item = item as? PasscodeStrengthRowItem else {
            return
        }
        var left: CGFloat = item.inset.left
        var width: CGFloat = frame.width - item.inset.left - item.inset.right
        if case let .modern(_, insets) = item.viewType {
            let mid = max(0, floorToScreenPixels(backingScaleFactor, (frame.width - item.blockWidth) / 2))
            left = mid + insets.left
            width = item.blockWidth - insets.left - insets.right
        }
        width = max(0, width)
        container.frame = NSMakeRect(left, 0, width, frame.height)
        let segmentCount = CGFloat(PasscodeStrengthRowView.segmentCount)
        let barsWidth = max(0, width - labelWidth - PasscodeStrengthRowView.labelSpacing)
        let segmentWidth = max(0, floor((barsWidth - PasscodeStrengthRowView.segmentGap * (segmentCount - 1)) / segmentCount))
        let y = floor((frame.height - PasscodeStrengthRowView.segmentHeight) / 2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, track) in tracks.enumerated() {
            track.frame = NSMakeRect(CGFloat(index) * (segmentWidth + PasscodeStrengthRowView.segmentGap), y, segmentWidth, PasscodeStrengthRowView.segmentHeight)
            let fill = fills[index]
            let transform = fill.transform
            fill.transform = CATransform3DIdentity
            fill.frame = track.bounds
            fill.transform = transform
        }
        CATransaction.commit()
        let size = label.textLayout?.layoutSize ?? .zero
        label.frame = NSMakeRect(width - size.width, floor((frame.height - size.height) / 2), size.width, size.height)
    }
}
