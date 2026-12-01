import AppKit
import TGUIKit

struct SetupStep {
    enum State: Hashable {
        case todo
        case working
        case done
        case failed
    }

    var state: State
    var title: String
    var detail: String
    var accessory: SettingsAccessory = .none
}

struct SetupJourney {
    var steps: [SetupStep]
    var progress: Double?
    var activity = ""
    var expanded: Bool?
    var toggle: (() -> Void)?

    var key: [AnyHashable] {
        var key: [AnyHashable] = []
        for step in steps {
            key.append(step.state)
            key.append(step.title)
            key.append(step.detail)
            key.append(step.accessory.signature ?? AnyHashable(0))
        }
        key.append(progress.map { Int($0 * 1000) } ?? -1)
        key.append(activity)
        key.append(expanded.map { $0 ? 1 : 0 } ?? -1)
        return key
    }
}

final class SettingsJourneyItem: TableRowItem {
    static let node: CGFloat = 28
    static let padding: CGFloat = 16
    static let gap: CGFloat = 20
    static let tube: CGFloat = 22
    static let line: CGFloat = 26
    let journey: SetupJourney
    let titles: [TextViewLayout]
    let details: [TextViewLayout]
    let activity: TextViewLayout?
    private(set) var tops: [CGFloat] = []
    private(set) var blocks: [CGFloat] = []
    private(set) var body: CGFloat = 0
    private let id: AnyHashable

    init(_ size: NSSize, id: AnyHashable, journey: SetupJourney) {
        self.id = id
        self.journey = journey
        self.titles = journey.steps.map { step in
            TextViewLayout(L10n.directionalText(.initialize(string: step.title, color: presentation.colors.text, font: .medium(14))), maximumNumberOfLines: 1, truncationType: .end, alignment: SettingsTheme.textAlignment)
        }
        self.details = journey.steps.map { step in
            TextViewLayout(L10n.directionalText(.initialize(string: step.detail, color: step.state == .failed ? presentation.colors.text.withAlphaComponent(0.86) : presentation.colors.grayText, font: .monospacedDigitSystemFont(ofSize: 12, weight: .regular))), maximumNumberOfLines: 4, alignment: SettingsTheme.textAlignment)
        }
        self.activity = journey.progress == nil ? nil : TextViewLayout(L10n.directionalText(.initialize(string: journey.activity, color: presentation.colors.grayText, font: .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular))), maximumNumberOfLines: 1, truncationType: .end, alignment: SettingsTheme.textAlignment)
        super.init(size)
    }

    override var stableId: AnyHashable { id }

    var textLeft: CGFloat {
        return SettingsJourneyItem.padding + SettingsJourneyItem.node + 12
    }

    var more: SettingsAccessory {
        guard let expanded = journey.expanded, let toggle = journey.toggle else { return .none }
        return .button(expanded ? L10n.tr("setupJourney.hide.steps") : L10n.tr("setupJourney.show.steps"), destructive: false, enabled: true, toggle) //TODOLANG
    }

    override func makeSize(_ width: CGFloat = CGFloat.greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let card = width - SettingsTheme.inset(width) * 2
        var y = SettingsJourneyItem.padding
        tops = []
        blocks = []
        for (index, step) in journey.steps.enumerated() {
            let trailing = step.accessory.width > 0 ? step.accessory.width + SettingsTheme.spacing : 0
            let room = max(80, card - textLeft - SettingsJourneyItem.padding - trailing)
            titles[index].measure(width: room)
            details[index].measure(width: room)
            let block = titles[index].layoutSize.height + 3 + details[index].layoutSize.height
            tops.append(y)
            blocks.append(block)
            var height = max(SettingsJourneyItem.node, block + 5)
            if index == journey.steps.count - 1, journey.progress != nil {
                activity?.measure(width: max(80, card - textLeft - SettingsJourneyItem.padding - more.width - SettingsTheme.spacing))
                height = 5 + block + 8 + SettingsJourneyItem.tube + 2 + SettingsJourneyItem.line
            }
            y += height + SettingsJourneyItem.gap
        }
        body = y - SettingsJourneyItem.gap + SettingsJourneyItem.padding
        return result
    }

    override var height: CGFloat { body + 6 }

    override func viewClass() -> AnyClass { SettingsJourneyView.self }
}

private final class SetupNode {
    let host = CALayer()
    private let ring = CAShapeLayer()
    private let disc = CALayer()
    private let label = CALayer()
    private let check = CAShapeLayer()
    private let arc = CAShapeLayer()
    private var state: SetupStep.State?
    private var palette = ""
    private let number: Int

    init(number: Int) {
        self.number = number
        let side = SettingsJourneyItem.node
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        host.bounds = bounds
        let circle = CGPath(ellipseIn: bounds.insetBy(dx: 0.75, dy: 0.75), transform: nil)
        ring.path = circle
        ring.fillColor = nil
        ring.lineWidth = 1.5
        disc.cornerRadius = side / 2
        arc.path = CGPath(ellipseIn: bounds.insetBy(dx: 1, dy: 1), transform: nil)
        arc.fillColor = nil
        arc.lineWidth = 2
        arc.lineCap = .round
        arc.strokeEnd = 0.3
        let tick = CGMutablePath()
        tick.move(to: CGPoint(x: side * 0.3, y: side * 0.52))
        tick.addLine(to: CGPoint(x: side * 0.44, y: side * 0.66))
        tick.addLine(to: CGPoint(x: side * 0.71, y: side * 0.36))
        check.path = tick
        check.fillColor = nil
        check.lineWidth = 2.2
        check.lineCap = .round
        check.lineJoin = .round
        for layer in [ring, disc, label, check, arc] {
            layer.frame = bounds
            host.addSublayer(layer)
        }
    }

    private static func glyph(_ text: String, _ color: NSColor) -> CGImage? {
        let side = SettingsJourneyItem.node
        let string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: color])
        return generateImage(NSMakeSize(side, side), contextGenerator: { size, context in
            context.clear(CGRect(origin: .zero, size: size))
            let previous = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            let bounds = string.size()
            string.draw(at: NSMakePoint((size.width - bounds.width) / 2, (size.height - bounds.height) / 2))
            NSGraphicsContext.current = previous
        })
    }

    func set(_ next: SetupStep.State, animated: Bool, spins: Bool) {
        let text = presentation.colors.text
        let ink = SettingsTheme.monochrome ? text : presentation.colors.accent
        let done = SettingsTheme.tint(SettingsColors.mint)
        let name = "\(text.hexString)|\(ink.hexString)|\(presentation.colors.background.hexString)"
        let previous = state
        let changed = previous != next || palette != name
        state = next
        palette = name
        if changed {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            disc.backgroundColor = done.cgColor
            check.strokeColor = presentation.colors.background.cgColor
            arc.strokeColor = ink.cgColor
            switch next {
            case .todo:
                ring.strokeColor = text.withAlphaComponent(0.24).cgColor
                label.contents = SetupNode.glyph("\(number)", text.withAlphaComponent(0.8))
            case .working:
                ring.strokeColor = text.withAlphaComponent(0.12).cgColor
                label.contents = SetupNode.glyph("\(number)", text)
            case .failed:
                ring.strokeColor = SettingsColors.amber.cgColor
                label.contents = SetupNode.glyph("!", SettingsColors.amber)
            case .done:
                ring.strokeColor = done.cgColor
            }
            disc.opacity = next == .done ? 1 : 0
            check.opacity = next == .done ? 1 : 0
            check.strokeEnd = 1
            label.opacity = next == .done ? 0 : 1
            ring.opacity = next == .done ? 0 : 1
            arc.opacity = next == .working ? 1 : 0
            CATransaction.commit()
        }
        if next == .working, spins {
            SettingsSpin.rotate(arc, period: 0.8, from: 0)
        } else {
            arc.removeAnimation(forKey: "spin")
        }
        guard animated, changed, let previous, previous != next else { return }
        if next == .done {
            disc.settingsPop(from: 0.2, stiffness: 380, damping: 17)
            let draw = CABasicAnimation(keyPath: "strokeEnd")
            draw.fromValue = 0
            draw.toValue = 1
            draw.duration = 0.3
            draw.beginTime = CACurrentMediaTime() + 0.1
            draw.fillMode = .backwards
            draw.timingFunction = CAMediaTimingFunction(name: .easeOut)
            check.add(draw, forKey: "draw")
            for layer in [label, ring] {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 1
                fade.toValue = 0
                fade.duration = 0.16
                layer.add(fade, forKey: "fade")
            }
        } else {
            for layer in [label, ring, arc, disc, check] {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.2
                layer.add(fade, forKey: "swap")
            }
        }
    }
}

final class SettingsJourneyView: TableRowView {
    private let card = View()
    private var nodes: [SetupNode] = []
    private var rails: [(base: CALayer, fill: CALayer)] = []
    private var titles: [TextView] = []
    private var details: [SettingsStreamText] = []
    private var slots: [SettingsAccessorySlot] = []
    private var states: [SetupStep.State] = []
    private var tube: SettingsProgressView?
    private let activity = SettingsStreamText(frame: .zero)
    private let more = SettingsAccessorySlot()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        card.layer?.cornerRadius = 10
        card.layer?.cornerCurve = .continuous
        addSubview(card)
        activity.isHidden = true
        card.addSubview(activity)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var backdorColor: NSColor { presentation.colors.listBackground }

    private func build(_ count: Int) {
        guard nodes.count != count, let host = card.layer else { return }
        nodes.forEach { $0.host.removeFromSuperlayer() }
        rails.forEach {
            $0.base.removeFromSuperlayer()
            $0.fill.removeFromSuperlayer()
        }
        titles.forEach { $0.removeFromSuperview() }
        details.forEach { $0.removeFromSuperview() }
        slots.forEach { $0.view?.removeFromSuperview() }
        nodes = (0 ..< count).map { SetupNode(number: $0 + 1) }
        rails = (0 ..< max(0, count - 1)).map { _ in
            let base = CALayer()
            let fill = CALayer()
            fill.anchorPoint = CGPoint(x: 0.5, y: 0)
            host.addSublayer(base)
            host.addSublayer(fill)
            return (base, fill)
        }
        nodes.forEach { host.addSublayer($0.host) }
        titles = (0 ..< count).map { _ in
            let view = TextView()
            view.userInteractionEnabled = false
            view.isSelectable = false
            card.addSubview(view)
            return view
        }
        details = (0 ..< count).map { _ in
            let view = SettingsStreamText(frame: .zero)
            card.addSubview(view)
            return view
        }
        slots = (0 ..< count).map { _ in SettingsAccessorySlot() }
        states = []
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        let reuse = self.item?.stableId == item.stableId
        super.set(item: item, animated: animated)
        guard let item = item as? SettingsJourneyItem else { return }
        let motion = animated && reuse && window != nil && SettingsMotion.enabled
        let steps = item.journey.steps
        build(steps.count)
        card.backgroundColor = presentation.colors.background
        let previous = states
        states = steps.map(\.state)
        for (index, step) in steps.enumerated() {
            nodes[index].set(step.state, animated: motion, spins: window != nil && SettingsMotion.enabled)
            titles[index].update(item.titles[index])
            details[index].update(item.details[index], animated: motion)
            slots[index].update(step.accessory, in: card, reuse: reuse, animated: motion)
        }
        let flows = item.journey.progress != nil
        if flows, let fraction = item.journey.progress {
            let accessory = SettingsAccessory.progress(fraction, SettingsColors.accent)
            if let tube {
                _ = tube.update(accessory, animated: motion)
            } else {
                let view = SettingsProgressView(fraction, color: SettingsColors.accent)
                card.addSubview(view)
                tube = view
                if motion {
                    SettingsMotion.appear(view)
                }
            }
            if let layout = item.activity {
                activity.update(layout, animated: motion && !activity.isHidden)
            }
            if activity.isHidden {
                activity.isHidden = false
                if motion {
                    SettingsMotion.appear(activity)
                }
            }
        } else {
            tube?.removeFromSuperview()
            tube = nil
            activity.isHidden = true
        }
        more.update(item.more, in: card, reuse: reuse, animated: motion)
        needsLayout = true
        layoutSubtreeIfNeeded()
        tint(previous, animated: motion)
        if motion {
            celebrate(previous)
        }
    }

    private func tint(_ previous: [SetupStep.State], animated: Bool) {
        let text = presentation.colors.text
        let done = SettingsTheme.tint(SettingsColors.mint)
        for (index, rail) in rails.enumerated() {
            let filled = states[index] == .done
            let was = index < previous.count && previous[index] == .done
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            rail.base.backgroundColor = text.withAlphaComponent(0.12).cgColor
            rail.fill.backgroundColor = done.cgColor
            rail.fill.transform = CATransform3DMakeScale(1, filled ? 1 : 0.0001, 1)
            rail.fill.opacity = filled ? 1 : 0
            CATransaction.commit()
            guard animated, filled, !was, !previous.isEmpty else { continue }
            let grow = CABasicAnimation(keyPath: "transform.scale.y")
            grow.fromValue = 0.0001
            grow.toValue = 1
            grow.duration = 0.42
            grow.beginTime = CACurrentMediaTime() + 0.18
            grow.fillMode = .backwards
            grow.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.2, 1)
            rail.fill.add(grow, forKey: "grow")
        }
    }

    private func celebrate(_ previous: [SetupStep.State]) {
        guard let host = card.layer, previous.count == states.count else { return }
        let color = SettingsTheme.tint(SettingsColors.mint)
        for (index, state) in states.enumerated() where state == .done && previous[index] != .done {
            let frame = nodes[index].host.frame
            let centre = CGPoint(x: frame.midX, y: frame.midY)
            SettingsRipple.emit(in: host, at: centre, color: color, from: SettingsJourneyItem.node / 2, to: 34)
            SettingsRipple.burst(in: host, at: centre, color: color, count: 10, reach: 30)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let item = item as? SettingsJourneyItem else { return }
        for (index, step) in item.journey.steps.enumerated() where index < nodes.count {
            nodes[index].set(step.state, animated: false, spins: window != nil && SettingsMotion.enabled)
        }
    }

    override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        guard let item = item as? SettingsJourneyItem, nodes.count == item.journey.steps.count, item.tops.count == nodes.count else { return }
        let rect = NSMakeRect(SettingsTheme.inset(size.width), 0, size.width - SettingsTheme.inset(size.width) * 2, item.body)
        transition.updateFrame(view: card, frame: rect)
        let side = SettingsJourneyItem.node
        let padding = SettingsJourneyItem.padding
        let left = item.textLeft
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, node) in nodes.enumerated() {
            node.host.position = CGPoint(x: padding + side / 2, y: item.tops[index] + side / 2)
        }
        for (index, rail) in rails.enumerated() {
            let top = item.tops[index] + side + 5
            let bottom = item.tops[index + 1] - 5
            let frame = CGRect(x: padding + side / 2 - 1, y: top, width: 2, height: max(0, bottom - top))
            rail.base.frame = frame
            rail.base.cornerRadius = 1
            rail.fill.bounds = CGRect(origin: .zero, size: frame.size)
            rail.fill.position = CGPoint(x: frame.midX, y: frame.minY)
            rail.fill.cornerRadius = 1
        }
        CATransaction.commit()
        for index in nodes.indices {
            let top = item.tops[index]
            let title = titles[index]
            transition.updateFrame(view: title, frame: NSRect(origin: NSMakePoint(left, top + 5), size: title.frame.size))
            let detail = details[index]
            transition.updateFrame(view: detail, frame: NSRect(origin: NSMakePoint(left, top + 5 + item.titles[index].layoutSize.height + 3), size: detail.frame.size))
            if let view = slots[index].view {
                let placement = slots[index].placement(transition)
                let viewSize = view.frame.size
                let middle = top + max(side, min(item.blocks[index] + 5, 48)) / 2
                placement.updateFrame(view: view, frame: NSRect(origin: NSMakePoint(rect.width - padding - viewSize.width, floor(middle - viewSize.height / 2)), size: viewSize))
            }
        }
        guard let last = item.tops.last, let block = item.blocks.last else { return }
        let below = last + 5 + block + 8
        if let tube {
            transition.updateFrame(view: tube, frame: NSMakeRect(left, below, rect.width - left - padding, SettingsJourneyItem.tube))
        }
        let line = below + SettingsJourneyItem.tube + 2
        transition.updateFrame(view: activity, frame: NSRect(origin: NSMakePoint(left, line + floor((SettingsJourneyItem.line - activity.frame.height) / 2)), size: activity.frame.size))
        if let view = more.view {
            let placement = more.placement(transition)
            let viewSize = view.frame.size
            placement.updateFrame(view: view, frame: NSRect(origin: NSMakePoint(rect.width - padding - viewSize.width, line + floor((SettingsJourneyItem.line - viewSize.height) / 2)), size: viewSize))
        }
    }
}
