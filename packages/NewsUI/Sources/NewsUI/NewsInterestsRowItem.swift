import Localization
import Cocoa
import TGUIKit
import TelegramCore
import TelegramContext
import TelegramTheme
import ColorPalette
import InlineStickerLayer

final class NewsInterestsRowItem: TableRowItem {
    struct Chip {
        let category: EngineInterestCategory
        let layout: TextViewLayout
        let selectedLayout: TextViewLayout
        let emojiLayout: TextViewLayout?
        let selectedEmojiLayout: TextViewLayout?
        let selected: Bool
        var frame: NSRect

        var hasCustomEmoji: Bool {
            return category.emojiFileId != nil
        }

        var hasEmoji: Bool {
            return hasCustomEmoji || emojiLayout != nil
        }
    }

    static let chipHeight: CGFloat = 28
    static let chipPadding: CGFloat = 12
    static let chipSpacing: CGFloat = 6
    static let emojiSize: CGFloat = 20
    static let emojiSpacing: CGFloat = 6

    let context: any AccountContextProtocol
    let iconLayout: TextViewLayout
    let title: String
    let titleLayout: TextViewLayout
    private(set) var chips: [Chip]
    let toggle: (Int32) -> Void
    private(set) var headerHeight: CGFloat = 0
    private var contentHeight: CGFloat = 0

    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, categories: [EngineInterestCategory], selected: Set<Int32>, acknowledged: Bool, toggle: @escaping (Int32) -> Void) {
        self.context = context
        self.iconLayout = TextViewLayout(.initialize(string: "📰", color: theme.colors.text, font: .normal(14)), maximumNumberOfLines: 1)
        self.title = acknowledged ? strings().newsInterestsRowItemAcknowledged : strings().newsInterestsRowItemInterests
        self.titleLayout = TextViewLayout(.initialize(string: title, color: theme.colors.text, font: .medium(.text)), maximumNumberOfLines: 1)
        self.chips = categories.map { category -> Chip in
            func emojiLayout(_ color: NSColor) -> TextViewLayout? {
                guard category.emojiFileId == nil, let emoji = category.emoji, !emoji.isEmpty else {
                    return nil
                }
                return TextViewLayout(.initialize(string: emoji, color: color, font: .normal(17)), maximumNumberOfLines: 1)
            }
            func layout(_ color: NSColor) -> TextViewLayout {
                return TextViewLayout(.initialize(string: category.title, color: color, font: .medium(.text)), maximumNumberOfLines: 1)
            }
            return Chip(category: category, layout: layout(theme.colors.accent), selectedLayout: layout(theme.colors.underSelectedColor), emojiLayout: emojiLayout(theme.colors.accent), selectedEmojiLayout: emojiLayout(theme.colors.underSelectedColor), selected: selected.contains(category.id), frame: .zero)
        }
        self.toggle = toggle
        super.init(initialSize, stableId: stableId)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)

        let inset = NewsPostRowItem.horizontalInset
        let padding = NewsInterestsRowItem.chipPadding
        let spacing = NewsInterestsRowItem.chipSpacing
        let chipHeight = NewsInterestsRowItem.chipHeight
        let emojiWidth = NewsInterestsRowItem.emojiSize + NewsInterestsRowItem.emojiSpacing

        iconLayout.measure(width: .greatestFiniteMagnitude)
        titleLayout.measure(width: max(width - inset * 2 - NewsPostRowItem.avatarSize - 6, 30))
        headerHeight = max(NewsPostRowItem.avatarSize, titleLayout.layoutSize.height)

        var x = inset
        var y = NewsPostRowItem.verticalInset + headerHeight + 11
        for index in chips.indices {
            chips[index].emojiLayout?.measure(width: .greatestFiniteMagnitude)
            chips[index].selectedEmojiLayout?.measure(width: .greatestFiniteMagnitude)
            let extra = chips[index].hasEmoji ? emojiWidth : 0
            chips[index].layout.measure(width: max(width - inset * 2 - padding * 2 - extra, 30))
            chips[index].selectedLayout.measure(width: max(width - inset * 2 - padding * 2 - extra, 30))
            let chipWidth = chips[index].layout.layoutSize.width + extra + padding * 2
            if x > inset && x + chipWidth > width - inset {
                x = inset
                y += chipHeight + spacing
            }
            chips[index].frame = NSMakeRect(x, y, chipWidth, chipHeight)
            x += chipWidth + spacing
        }
        contentHeight = y + chipHeight + NewsPostRowItem.verticalInset
        return true
    }

    override var height: CGFloat {
        return contentHeight
    }

    override var instantlyResize: Bool {
        return true
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func viewClass() -> AnyClass {
        return NewsInterestsRowView.self
    }

    override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(titleLayout.attributedString)
    }
}

private enum NewsKeyframe {
    case linear(CGFloat, Double)
    case ease(CGFloat, Double)
    case spring(CGFloat, Double, Double)
}

private func newsSpringValue(from: CGFloat, to: CGFloat, time: Double, response: Double, dampingRatio: Double) -> CGFloat {
    let omega = 2 * Double.pi / response
    let delta = Double(from - to)
    let value: Double
    if dampingRatio < 1 {
        let damped = omega * (1 - dampingRatio * dampingRatio).squareRoot()
        value = delta * exp(-dampingRatio * omega * time) * (cos(damped * time) + dampingRatio * omega / damped * sin(damped * time))
    } else {
        value = delta * exp(-omega * time) * (1 + omega * time)
    }
    return to + CGFloat(value)
}

private func newsSample(from start: CGFloat, _ frames: [NewsKeyframe], settle: Double) -> (values: [CGFloat], duration: Double) {
    let step = 1.0 / 60.0
    var values: [CGFloat] = [start]
    var current = start
    for (index, frame) in frames.enumerated() {
        let isLast = index == frames.count - 1
        switch frame {
        case let .linear(target, duration), let .ease(target, duration):
            let from = current
            let steps = max(1, Int((duration / step).rounded()))
            for i in 1 ... steps {
                var t = CGFloat(i) / CGFloat(steps)
                if case .ease = frame {
                    t = 1 - pow(1 - t, 3)
                }
                values.append(from + (target - from) * t)
            }
            current = target
        case let .spring(target, duration, dampingRatio):
            let from = current
            let total = isLast ? max(duration, settle) : duration
            let steps = max(1, Int((total / step).rounded()))
            for i in 1 ... steps {
                values.append(newsSpringValue(from: from, to: target, time: Double(i) * step, response: duration, dampingRatio: dampingRatio))
            }
            current = isLast ? target : values[values.count - 1]
        }
    }
    values[values.count - 1] = current
    return (values, Double(values.count - 1) * step)
}

private func newsEmojiImage(_ emoji: String, pointSize: CGFloat, scale: CGFloat) -> CGImage? {
    let string = NSAttributedString(string: emoji, attributes: [.font: NSFont.normal(pointSize)])
    let size = string.size()
    guard size.width > 0, size.height > 0, let context = CGContext(data: nil, width: Int(ceil(size.width * scale)), height: Int(ceil(size.height * scale)), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    context.scaleBy(x: scale, y: scale)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    string.draw(at: .zero)
    NSGraphicsContext.restoreGraphicsState()
    return context.makeImage()
}

private final class NewsInterestChipLabel: View {
    private let textView = TextView()
    let emojiView = View()
    private var emojiTextView: TextView?
    private var emojiLayer: InlineStickerItemLayer?
    private var emojiKey: String?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
        emojiView.isEventLess = true
        textView.userInteractionEnabled = false
        textView.isSelectable = false
        addSubview(emojiView)
        addSubview(textView)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(chip: NewsInterestsRowItem.Chip, selected: Bool, context: any AccountContextProtocol) {
        textView.update(selected ? chip.selectedLayout : chip.layout)
        let emojiSize = NSMakeSize(NewsInterestsRowItem.emojiSize, NewsInterestsRowItem.emojiSize)
        if let fileId = chip.category.emojiFileId {
            let key = "\(fileId)_\(selected)"
            if emojiKey != key {
                emojiLayer?.removeFromSuperlayer()
                let current = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: chip.category.emoji ?? ""), size: emojiSize, playPolicy: .framesCount(1), textColor: selected ? theme.colors.underSelectedColor : theme.colors.accent)
                current.superview = emojiView
                current.frame = emojiSize.bounds
                emojiView.layer?.addSublayer(current)
                current.isPlayable = true
                emojiLayer = current
                emojiKey = key
            }
        } else if let current = emojiLayer {
            current.removeFromSuperlayer()
            emojiLayer = nil
            emojiKey = nil
        }
        if let emojiLayout = selected ? chip.selectedEmojiLayout : chip.emojiLayout {
            let current: TextView
            if let view = emojiTextView {
                current = view
            } else {
                current = TextView()
                current.userInteractionEnabled = false
                current.isSelectable = false
                emojiView.addSubview(current)
                emojiTextView = current
            }
            current.update(emojiLayout)
        } else if let view = emojiTextView {
            view.removeFromSuperview()
            emojiTextView = nil
        }
        emojiView.isHidden = !chip.hasEmoji
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let emojiSize = NewsInterestsRowItem.emojiSize
        if emojiView.isHidden {
            textView.center()
        } else {
            emojiView.frame = NSMakeRect(NewsInterestsRowItem.chipPadding, floorToScreenPixels(backingScaleFactor, (frame.height - emojiSize) / 2), emojiSize, emojiSize)
            emojiTextView?.center()
            textView.setFrameOrigin(NSMakePoint(emojiView.frame.maxX + NewsInterestsRowItem.emojiSpacing, floorToScreenPixels(backingScaleFactor, (frame.height - textView.frame.height) / 2)))
        }
    }
}

private final class NewsInterestChipView: Control {
    private let baseLabel = NewsInterestChipLabel(frame: .zero)
    private let inkView = View()
    private let inkLabel = NewsInterestChipLabel(frame: .zero)
    private let inkMask = CAShapeLayer()
    private let shineView = View()
    private let shineLayer = CAGradientLayer()
    private static let shineRest: CGFloat = -1
    private static let shineEnd: CGFloat = 2
    private var isOn: Bool?
    private var tapPoint: NSPoint?
    private var sparkEmoji: String?
    var interestId: Int32?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        for view in [baseLabel, inkView, inkLabel, shineView] {
            view.isEventLess = true
        }
        addSubview(baseLabel)
        inkView.addSubview(inkLabel)
        inkView.layer?.mask = inkMask
        addSubview(inkView)
        shineView.layer?.masksToBounds = true
        shineLayer.colors = [NSColor.white.withAlphaComponent(0).cgColor, NSColor.white.withAlphaComponent(0.55).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        shineLayer.locations = [0, 0.5, 1]
        shineLayer.compositingFilter = "plusL"
        setShine(NewsInterestChipView.shineRest)
        shineView.layer?.addSublayer(shineLayer)
        addSubview(shineView)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        tapPoint = convert(event.locationInWindow, from: nil)
        super.mouseDown(with: event)
    }

    private func shinePoints(_ position: CGFloat) -> (start: CGPoint, end: CGPoint) {
        let width = max(frame.width, 1)
        let height = max(frame.height, 1)
        let normal = CGPoint(x: 0.5 * width * width, y: height * height)
        let scale = (0.25 * width * width + height * height) / (normal.x * normal.x + normal.y * normal.y)
        let start = CGPoint(x: position - 0.25, y: 0)
        return (start, CGPoint(x: start.x + normal.x * scale, y: start.y + normal.y * scale))
    }

    private func setShine(_ position: CGFloat) {
        let points = shinePoints(position)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shineLayer.startPoint = points.start
        shineLayer.endPoint = points.end
        CATransaction.commit()
    }

    private func inkPath(center: NSPoint, radius: CGFloat) -> CGPath {
        return CGPath(ellipseIn: NSMakeRect(center.x - radius, center.y - radius, radius * 2, radius * 2), transform: nil)
    }

    private func maxInkRadius(from point: NSPoint) -> CGFloat {
        let dx = max(point.x, frame.width - point.x)
        let dy = max(point.y, frame.height - point.y)
        return (dx * dx + dy * dy).squareRoot() + 2
    }

    func update(chip: NewsInterestsRowItem.Chip, context: any AccountContextProtocol, animated: Bool) {
        interestId = chip.category.id
        sparkEmoji = chip.category.emoji
        backgroundColor = theme.colors.accent.withAlphaComponent(0.1)
        inkView.backgroundColor = theme.colors.accent
        layer?.shadowColor = theme.colors.accent.cgColor
        layer?.shadowOffset = NSMakeSize(0, 2)
        baseLabel.update(chip: chip, selected: false, context: context)
        inkLabel.update(chip: chip, selected: true, context: context)
        setAccessibilityLabel(chip.category.title)
        setAccessibilityValue(chip.selected ? "1" : "0")
        let previous = isOn
        isOn = chip.selected
        needsLayout = true
        layoutSubtreeIfNeeded()
        if animated, let previous = previous, previous != chip.selected {
            animate(selected: chip.selected)
        } else {
            applyState()
        }
    }

    private func applyState() {
        let selected = isOn == true
        let center = NSMakePoint(frame.width / 2, frame.height / 2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        inkMask.path = inkPath(center: center, radius: selected ? maxInkRadius(from: center) : 0)
        layer?.shadowOpacity = selected ? 0.22 : 0
        layer?.shadowRadius = selected ? 6 : 0
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        let radius = frame.height / 2
        layer?.cornerRadius = radius
        for view in [baseLabel, inkView, inkLabel, shineView] {
            view.frame = bounds
        }
        inkView.layer?.cornerRadius = radius
        shineView.layer?.cornerRadius = radius
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shineLayer.frame = bounds
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        CATransaction.commit()
        if inkMask.animation(forKey: "ink") == nil {
            applyState()
        }
        if shineLayer.animation(forKey: "shine") == nil {
            setShine(NewsInterestChipView.shineRest)
        }
    }

    private func animate(selected: Bool) {
        guard let layer = layer else {
            return
        }
        let size = frame.size
        let origin = tapPoint ?? NSMakePoint(size.width / 2, size.height / 2)
        tapPoint = nil
        let radius = maxInkRadius(from: origin)
        let now = CACurrentMediaTime()

        let ink = CABasicAnimation(keyPath: "path")
        ink.fromValue = inkPath(center: origin, radius: selected ? 0 : radius)
        ink.toValue = inkPath(center: origin, radius: selected ? radius : 0)
        ink.duration = selected ? 0.42 : 0.32
        ink.timingFunction = CAMediaTimingFunction(name: selected ? .easeOut : .easeIn)
        inkMask.path = inkPath(center: origin, radius: selected ? radius : 0)
        inkMask.add(ink, forKey: "ink")

        let shadow = CABasicAnimation(keyPath: "shadowOpacity")
        shadow.fromValue = selected ? 0 : 0.22
        shadow.toValue = selected ? 0.22 : 0
        shadow.duration = ink.duration
        layer.shadowOpacity = selected ? 0.22 : 0
        layer.shadowRadius = 6
        layer.add(shadow, forKey: "shadowOpacity")

        let pop = newsSample(from: 1, [.ease(selected ? 1.08 : 0.94, 0.12), .spring(1, 0.45, 0.5)], settle: 0.7)
        let chipPop = CAKeyframeAnimation(keyPath: "transform")
        chipPop.values = pop.values.map { NSValue(caTransform3D: newsCenteredTransform(CATransform3DMakeScale($0, $0, 1), size: size)) }
        chipPop.duration = pop.duration
        chipPop.calculationMode = .linear
        layer.add(chipPop, forKey: "pop")

        let emojiScale = newsSample(from: 1, [.ease(selected ? 1.28 : 0.85, 0.14), .spring(1, 0.5, 0.5)], settle: 0.7)
        let emojiAngle = selected ? newsSample(from: 0, [.linear(-12, 0.1), .ease(8, 0.14), .spring(0, 0.4, 0.7)], settle: 0.6) : (values: [CGFloat(0)], duration: emojiScale.duration)
        let count = max(emojiScale.values.count, emojiAngle.values.count)
        let emojiSize = NSMakeSize(NewsInterestsRowItem.emojiSize, NewsInterestsRowItem.emojiSize)
        let emojiValues: [NSValue] = (0 ..< count).map { i in
            let scale = emojiScale.values[min(i, emojiScale.values.count - 1)]
            let angle = emojiAngle.values[min(i, emojiAngle.values.count - 1)] * .pi / 180
            let transform = CATransform3DScale(CATransform3DMakeRotation(angle, 0, 0, 1), scale, scale, 1)
            return NSValue(caTransform3D: newsCenteredTransform(transform, size: emojiSize))
        }
        for label in [baseLabel, inkLabel] {
            let emojiPop = CAKeyframeAnimation(keyPath: "transform")
            emojiPop.values = emojiValues
            emojiPop.duration = Double(count - 1) / 60
            label.emojiView.layer?.add(emojiPop, forKey: "pop")
        }

        guard selected else {
            return
        }

        let rest = shinePoints(NewsInterestChipView.shineRest)
        let end = shinePoints(NewsInterestChipView.shineEnd)
        let shineStart = CABasicAnimation(keyPath: "startPoint")
        shineStart.fromValue = NSValue(point: rest.start)
        shineStart.toValue = NSValue(point: end.start)
        let shineEnd = CABasicAnimation(keyPath: "endPoint")
        shineEnd.fromValue = NSValue(point: rest.end)
        shineEnd.toValue = NSValue(point: end.end)
        let shine = CAAnimationGroup()
        shine.animations = [shineStart, shineEnd]
        shine.duration = 0.8
        shine.beginTime = now + 0.12
        shine.fillMode = .backwards
        shine.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        shineLayer.add(shine, forKey: "shine")

        let burst = 0.66
        let steps = 40
        guard let rowView = superview else {
            return
        }
        let rippleInset: CGFloat = 10
        let rippleView = View(frame: frame.insetBy(dx: -rippleInset, dy: -rippleInset))
        rippleView.isEventLess = true
        rippleView.layer?.masksToBounds = false
        rowView.addSubview(rippleView, positioned: .above, relativeTo: self)
        let ripple = CAShapeLayer()
        ripple.fillColor = nil
        ripple.strokeColor = theme.colors.accent.cgColor
        ripple.lineWidth = 1.5
        ripple.opacity = 0
        ripple.frame = rippleView.bounds
        rippleView.layer?.addSublayer(ripple)
        let chipRect = rippleView.bounds.insetBy(dx: rippleInset, dy: rippleInset)
        let ripplePaths: [CGPath] = (0 ... steps).map { i in
            let p = CGFloat(i) / CGFloat(steps)
            let e = 1 - pow(1 - p, 2)
            let rect = chipRect.insetBy(dx: -7 * e, dy: -7 * e)
            return CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil)
        }
        let rippleOpacity: [NSNumber] = (0 ... steps).map { i in
            let p = CGFloat(i) / CGFloat(steps)
            return NSNumber(value: Float(i == 0 || i == steps ? 0 : 0.45 * pow(1 - p, 2)))
        }
        let ripplePath = CAKeyframeAnimation(keyPath: "path")
        ripplePath.values = ripplePaths
        let rippleFade = CAKeyframeAnimation(keyPath: "opacity")
        rippleFade.values = rippleOpacity
        let rippleGroup = CAAnimationGroup()
        rippleGroup.animations = [ripplePath, rippleFade]
        rippleGroup.duration = burst
        rippleGroup.beginTime = now + 0.02
        rippleGroup.completion = { [weak rippleView] _ in
            rippleView?.removeFromSuperview()
        }
        ripple.add(rippleGroup, forKey: "ripple")

        guard let emoji = sparkEmoji, !emoji.isEmpty, let rowLayer = rowView.layer else {
            return
        }
        let scale = backingScaleFactor
        let center = NSMakePoint(frame.minX + NewsInterestsRowItem.chipPadding + NewsInterestsRowItem.emojiSize / 2, frame.midY)
        for i in 0 ..< 5 {
            let angle = (-165 + Double(i) * 37.5 + Double.random(in: -9 ... 9)) * .pi / 180
            let distance = CGFloat.random(in: 24 ... 36)
            let dx = CGFloat(cos(angle)) * distance
            let dy = CGFloat(sin(angle)) * distance
            let spin = Double.random(in: -50 ... 50) * .pi / 180
            guard let image = newsEmojiImage(emoji, pointSize: CGFloat.random(in: 11 ... 13), scale: scale) else {
                continue
            }
            let spark = CALayer()
            let sparkSize = NSMakeSize(CGFloat(image.width) / scale, CGFloat(image.height) / scale)
            spark.contents = image
            spark.contentsScale = scale
            spark.frame = NSMakeRect(center.x - sparkSize.width / 2, center.y - sparkSize.height / 2, sparkSize.width, sparkSize.height)
            spark.opacity = 0
            rowLayer.insertSublayer(spark, below: layer)
            var transforms: [NSValue] = []
            var opacities: [NSNumber] = []
            for step in 0 ... steps {
                let p = CGFloat(step) / CGFloat(steps)
                let move = 1 - pow(1 - p, 3)
                let sparkScale = p < 0.22 ? 0.35 + 0.65 * (p / 0.22) : 1 - 0.45 * ((p - 0.22) / 0.78)
                let fade = p < 0.06 ? 0 : p < 0.2 ? (p - 0.06) / 0.14 : (p > 0.5 ? max(0, 1 - (p - 0.5) / 0.5) : 1)
                var transform = CATransform3DMakeTranslation(dx * move, dy * move + 8 * p * p, 0)
                transform = CATransform3DRotate(transform, CGFloat(spin) * move, 0, 0, 1)
                transform = CATransform3DScale(transform, sparkScale, sparkScale, 1)
                transforms.append(NSValue(caTransform3D: newsCenteredTransform(transform, size: sparkSize)))
                opacities.append(NSNumber(value: Float(fade)))
            }
            let flight = CAKeyframeAnimation(keyPath: "transform")
            flight.values = transforms
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = opacities
            let group = CAAnimationGroup()
            group.animations = [flight, fade]
            group.duration = burst
            group.beginTime = now + 0.02
            group.completion = { [weak spark] _ in
                spark?.removeFromSuperlayer()
            }
            spark.add(group, forKey: "spark")
        }
    }
}

private final class NewsInterestsRowView: TableRowView {
    private let iconView = TextView()
    private let titleView = DynamicCounterTextView(frame: .zero)
    private let separatorView = View()
    private var chipViews: [NewsInterestChipView] = []
    private var appliedTitle: String?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.userInteractionEnabled = false
        iconView.isSelectable = false
        titleView.isEventLess = true
        titleView.layer?.masksToBounds = false
        addSubview(iconView)
        addSubview(titleView)
        addSubview(separatorView)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func updateColors() {
        super.updateColors()
        separatorView.backgroundColor = theme.colors.border
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)

        guard let item = item as? NewsInterestsRowItem else {
            return
        }

        iconView.update(item.iconLayout)
        let value = DynamicCounterTextView.make(for: item.title, count: item.title, font: .medium(.text), textColor: theme.colors.text, width: .greatestFiniteMagnitude, kerned: true, rolling: true)
        titleView.update(value, animated: animated && appliedTitle != nil && appliedTitle != item.title)
        titleView.setFrameSize(value.size)
        appliedTitle = item.title

        while chipViews.count > item.chips.count {
            chipViews.removeLast().removeFromSuperview()
        }
        while chipViews.count < item.chips.count {
            let view = NewsInterestChipView(frame: .zero)
            view.set(handler: { [weak self] control in
                guard let control = control as? NewsInterestChipView, let id = control.interestId, let item = self?.item as? NewsInterestsRowItem else {
                    return
                }
                item.toggle(id)
            }, for: .Click)
            addSubview(view)
            chipViews.append(view)
        }
        for (view, chip) in zip(chipViews, item.chips) {
            view.frame = chip.frame
            view.update(chip: chip, context: item.context, animated: animated)
        }

        updateColors()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        if let item = item as? NewsInterestsRowItem {
            let inset = NewsPostRowItem.horizontalInset
            let top = NewsPostRowItem.verticalInset
            let avatarSize = NewsPostRowItem.avatarSize
            iconView.setFrameOrigin(NSMakePoint(inset + floorToScreenPixels(backingScaleFactor, (avatarSize - iconView.frame.width) / 2), top + floorToScreenPixels(backingScaleFactor, (item.headerHeight - iconView.frame.height) / 2)))
            titleView.setFrameOrigin(NSMakePoint(inset + avatarSize + 6, top + floorToScreenPixels(backingScaleFactor, (item.headerHeight - titleView.frame.height) / 2)))
            for (view, chip) in zip(chipViews, item.chips) {
                view.frame = chip.frame
            }
        }
        separatorView.frame = NSMakeRect(NewsPostRowItem.horizontalInset, frame.height - .borderSize, frame.width - NewsPostRowItem.horizontalInset * 2, .borderSize)
    }
}

final class NewsEmptyRowItem: TableRowItem {
    static let sideInset: CGFloat = 32
    static let verticalInset: CGFloat = 32
    static let actionSpacing: CGFloat = 12
    static var actionFont: NSFont { .medium(.header) }

    let textLayout: TextViewLayout
    let actionTitle: String?
    let action: (() -> Void)?
    private let actionLayout: TextViewLayout?

    init(_ initialSize: NSSize, stableId: AnyHashable, text: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.textLayout = TextViewLayout(.initialize(string: text, color: theme.colors.grayText, font: .normal(.text)), alignment: .center)
        self.actionTitle = actionTitle
        self.action = action
        self.actionLayout = actionTitle.map {
            TextViewLayout(.initialize(string: $0, color: theme.colors.accent, font: NewsEmptyRowItem.actionFont), maximumNumberOfLines: 1)
        }
        super.init(initialSize, stableId: stableId)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        textLayout.measure(width: max(width - NewsEmptyRowItem.sideInset * 2, 30))
        actionLayout?.measure(width: .greatestFiniteMagnitude)
        return true
    }

    override var height: CGFloat {
        var height = NewsEmptyRowItem.verticalInset + textLayout.layoutSize.height + NewsEmptyRowItem.verticalInset
        if let actionLayout = actionLayout {
            height += NewsEmptyRowItem.actionSpacing + actionLayout.layoutSize.height + 8
        }
        return height
    }

    override var instantlyResize: Bool {
        return true
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func viewClass() -> AnyClass {
        return NewsEmptyRowView.self
    }

    override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(textLayout.attributedString)
    }
}

private final class NewsEmptyRowView: TableRowView {
    private let textView = TextView()
    private var actionButton: TextButton?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        textView.userInteractionEnabled = false
        textView.isSelectable = false
        addSubview(textView)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? NewsEmptyRowItem else {
            return
        }
        textView.update(item.textLayout)
        if let title = item.actionTitle {
            let button: TextButton
            if let current = actionButton {
                button = current
            } else {
                button = TextButton()
                button.autohighlight = false
                button.scaleOnClick = true
                button.set(handler: { [weak self] _ in
                    (self?.item as? NewsEmptyRowItem)?.action?()
                }, for: .Click)
                addSubview(button)
                actionButton = button
            }
            button.set(font: NewsEmptyRowItem.actionFont, for: .Normal)
            button.set(color: theme.colors.accent, for: .Normal)
            button.set(text: title, for: .Normal)
            _ = button.sizeToFit(NSMakeSize(12, 8))
        } else if let button = actionButton {
            button.removeFromSuperview()
            actionButton = nil
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        textView.setFrameOrigin(NSMakePoint(floorToScreenPixels(backingScaleFactor, (frame.width - textView.frame.width) / 2), NewsEmptyRowItem.verticalInset))
        if let button = actionButton {
            button.setFrameOrigin(NSMakePoint(floorToScreenPixels(backingScaleFactor, (frame.width - button.frame.width) / 2), textView.frame.maxY + NewsEmptyRowItem.actionSpacing))
        }
    }
}
