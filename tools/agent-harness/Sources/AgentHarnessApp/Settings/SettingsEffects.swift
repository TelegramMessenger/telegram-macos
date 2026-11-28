import AppKit
import QuartzCore
import TGUIKit

private final class SettingsRevealView: NSView {
    private let mask = CAShapeLayer()
    private let ring = CAShapeLayer()

    init(frame: NSRect, image: CGImage) {
        super.init(frame: frame)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        layer?.contents = image
        layer?.contentsGravity = .resize
        mask.fillRule = .evenOdd
        mask.frame = bounds
        layer?.mask = mask
        ring.fillColor = nil
        ring.lineWidth = 2
        ring.frame = bounds
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    private func hole(_ center: CGPoint, _ radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addRect(bounds.insetBy(dx: -2, dy: -2))
        path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        return path
    }

    private func circle(_ center: CGPoint, _ radius: CGFloat) -> CGPath {
        return CGPath(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2), transform: nil)
    }

    func play(from center: CGPoint, color: NSColor, in host: CALayer, done: @escaping () -> Void) {
        let corners = [CGPoint(x: bounds.minX, y: bounds.minY), CGPoint(x: bounds.maxX, y: bounds.minY), CGPoint(x: bounds.minX, y: bounds.maxY), CGPoint(x: bounds.maxX, y: bounds.maxY)]
        let reach = corners.map { hypot($0.x - center.x, $0.y - center.y) }.max() ?? bounds.width
        let duration = SettingsReveal.duration
        let timing = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.2, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.path = hole(center, reach + 4)
        ring.path = circle(center, reach + 4)
        ring.strokeColor = color.withAlphaComponent(0.22).cgColor
        ring.opacity = 0
        host.addSublayer(ring)
        CATransaction.commit()
        CATransaction.begin()
        CATransaction.setCompletionBlock { [ring] in
            ring.removeFromSuperlayer()
            done()
        }
        let open = CABasicAnimation(keyPath: "path")
        open.fromValue = hole(center, 2)
        open.toValue = hole(center, reach + 4)
        open.duration = duration
        open.timingFunction = timing
        mask.add(open, forKey: "reveal")
        let front = CABasicAnimation(keyPath: "path")
        front.fromValue = circle(center, 2)
        front.toValue = circle(center, reach + 4)
        front.duration = duration
        front.timingFunction = timing
        ring.add(front, forKey: "reveal")
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.12, 0.7, 1]
        fade.duration = duration
        ring.add(fade, forKey: "fade")
        CATransaction.commit()
    }
}

@MainActor
enum SettingsReveal {
    static let duration: Double = 0.55
    static weak var source: NSView?
    private static weak var running: NSView?

    static func run(_ window: Window, _ root: NSView, change: () -> Void) {
        guard SettingsMotion.enabled, window.isVisible, window.occlusionState.contains(.visible), running == nil, let image = window.windowImageShot() else {
            change()
            return
        }
        var origin = root.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if let source, source.window === window {
            origin = root.convert(NSMakePoint(source.bounds.midX, source.bounds.midY), from: source)
        }
        let frame = root.bounds
        let cover = SettingsRevealView(frame: frame, image: image)
        root.addSubview(cover)
        running = cover
        change()
        root.layoutSubtreeIfNeeded()
        let center = cover.convert(origin, from: root)
        guard let host = root.layer else {
            cover.removeFromSuperview()
            return
        }
        cover.play(from: center, color: presentation.colors.text, in: host) { [weak cover] in
            cover?.removeFromSuperview()
        }
    }
}

private final class SettingsMorphWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
enum SettingsWindowMorph {
    static let openDuration: Double = 0.42
    static let closeDuration: Double = 0.3
    private static var stage: NSWindow?

    private static func makeStage(on screen: NSScreen) -> (NSWindow, CALayer)? {
        stage?.orderOut(nil)
        let window = SettingsMorphWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        window.contentView = view
        guard let host = view.layer else { return nil }
        stage = window
        return (window, host)
    }

    private static func card(_ image: CGImage?, frame: CGRect, radius: CGFloat) -> CALayer {
        let card = CALayer()
        card.bounds = CGRect(origin: .zero, size: frame.size)
        card.position = CGPoint(x: frame.midX, y: frame.midY)
        card.shadowColor = NSColor.black.cgColor
        card.shadowOpacity = 0.28
        card.shadowRadius = 24
        card.shadowOffset = CGSize(width: 0, height: -10)
        let face = CALayer()
        face.frame = card.bounds
        face.cornerRadius = radius
        face.cornerCurve = .continuous
        face.masksToBounds = true
        face.backgroundColor = presentation.colors.listBackground.cgColor
        face.contents = image
        face.contentsGravity = .resize
        card.addSublayer(face)
        return card
    }

    private static func finish(_ window: NSWindow) {
        window.orderOut(nil)
        if stage === window {
            stage = nil
        }
    }

    static func usable(_ source: NSRect?, _ window: NSWindow) -> (NSScreen, NSRect)? {
        guard SettingsMotion.enabled, let source, source.width > 4, let screen = window.screen ?? NSScreen.main, screen.frame.intersects(source), !window.styleMask.contains(.fullScreen) else { return nil }
        return (screen, source)
    }

    private static var opening = false
    private(set) static var busy = false

    static func open(_ window: Window, from source: NSRect?, show: @escaping () -> Void, done: @escaping () -> Void) {
        guard !opening else { return }
        guard !window.isVisible, !window.isMiniaturized, let (screen, source) = usable(source, window) else {
            show()
            done()
            return
        }
        opening = true
        busy = true
        let level = window.level
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        window.alphaValue = 1
        window.orderFrontRegardless()
        window.displayIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) {
            let image = window.windowImageShot()
            window.alphaValue = 0
            window.level = level
            opening = false
            guard let image, let (stageWindow, host) = makeStage(on: screen) else {
                window.alphaValue = 1
                busy = false
                show()
                done()
                return
            }
            let target = window.frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
            let start = source.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
            let layer = card(image, frame: target, radius: 16)
            let scale = max(0.04, min(start.width / target.width, start.height / target.height))
            host.addSublayer(layer)
            stageWindow.orderFrontRegardless()
            show()
            let grow = CASpringAnimation(keyPath: "transform.scale")
            grow.fromValue = scale
            grow.toValue = 1
            grow.mass = 1
            grow.stiffness = 380
            grow.damping = 34
            grow.duration = grow.settlingDuration
            let move = CASpringAnimation(keyPath: "position")
            move.fromValue = CGPoint(x: start.midX, y: start.midY)
            move.toValue = layer.position
            move.mass = 1
            move.stiffness = 380
            move.damping = 34
            move.duration = move.settlingDuration
            let appear = CABasicAnimation(keyPath: "opacity")
            appear.fromValue = 0
            appear.toValue = 1
            appear.duration = 0.09
            layer.add(grow, forKey: "grow")
            layer.add(move, forKey: "move")
            layer.add(appear, forKey: "appear")
            DispatchQueue.main.asyncAfter(deadline: .now() + openDuration) {
                window.alphaValue = 1
                busy = false
                done()
                CATransaction.begin()
                CATransaction.setCompletionBlock {
                    finish(stageWindow)
                }
                let leave = CABasicAnimation(keyPath: "opacity")
                leave.fromValue = 1
                leave.toValue = 0
                leave.duration = 0.12
                layer.opacity = 0
                layer.add(leave, forKey: "leave")
                CATransaction.commit()
            }
        }
    }

    static func snapshot(of view: NSView) -> (CGImage, NSRect)? {
        guard let window = view.window as? Window, window.occlusionState.contains(.visible), let image = window.windowImageShot() else { return nil }
        let local = view.convert(view.bounds, to: nil)
        let scale = CGFloat(image.width) / max(1, window.frame.width)
        guard let piece = image.cropping(to: CGRect(x: local.minX * scale, y: (window.frame.height - local.maxY) * scale, width: local.width * scale, height: local.height * scale)) else { return nil }
        return (piece, window.convertToScreen(local))
    }

    static func zoom(_ image: CGImage, from source: NSRect, to target: NSRect, shown: @escaping () -> Void) -> Bool {
        guard SettingsMotion.enabled, let screen = NSScreen.screens.first(where: { $0.frame.intersects(target) }) ?? NSScreen.main, let (stageWindow, host) = makeStage(on: screen) else { return false }
        let start = source.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let end = target.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let layer = card(image, frame: end, radius: 12)
        host.addSublayer(layer)
        stageWindow.orderFrontRegardless()
        let scale = CGSize(width: start.width / max(1, end.width), height: start.height / max(1, end.height))
        let grow = CASpringAnimation(keyPath: "transform")
        grow.fromValue = CATransform3DMakeScale(scale.width, scale.height, 1)
        grow.toValue = CATransform3DIdentity
        let move = CASpringAnimation(keyPath: "position")
        move.fromValue = CGPoint(x: start.midX, y: start.midY)
        move.toValue = layer.position
        for spring in [grow, move] {
            spring.mass = 1
            spring.stiffness = 300
            spring.damping = 31
            spring.duration = spring.settlingDuration
        }
        layer.add(grow, forKey: "grow")
        layer.add(move, forKey: "move")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.46) {
            shown()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                CATransaction.begin()
                CATransaction.setCompletionBlock {
                    finish(stageWindow)
                }
                let leave = CABasicAnimation(keyPath: "opacity")
                leave.fromValue = 1
                leave.toValue = 0
                leave.duration = 0.22
                layer.opacity = 0
                layer.add(leave, forKey: "leave")
                CATransaction.commit()
            }
        }
        return true
    }

    static func close(_ window: Window, to source: NSRect?) -> Bool {
        guard window.isVisible, window.occlusionState.contains(.visible), let (screen, source) = usable(source, window), let image = window.windowImageShot(), let (stageWindow, host) = makeStage(on: screen) else {
            return false
        }
        let from = window.frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let end = source.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let layer = card(image, frame: from, radius: 16)
        let scale = max(0.04, min(end.width / from.width, end.height / from.height))
        host.addSublayer(layer)
        stageWindow.orderFrontRegardless()
        let timing = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.9, 0.5)
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            finish(stageWindow)
        }
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1
        shrink.toValue = scale
        shrink.duration = closeDuration
        shrink.timingFunction = timing
        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = layer.position
        move.toValue = CGPoint(x: end.midX, y: end.midY)
        move.duration = closeDuration
        move.timingFunction = timing
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]
        fade.keyTimes = [0, 0.55, 1]
        fade.duration = closeDuration
        layer.opacity = 0
        layer.transform = CATransform3DMakeScale(scale, scale, 1)
        layer.position = CGPoint(x: end.midX, y: end.midY)
        layer.add(shrink, forKey: "shrink")
        layer.add(move, forKey: "move")
        layer.add(fade, forKey: "fade")
        CATransaction.commit()
        return true
    }
}

extension CALayer {
    func settingsScale(_ scale: CGFloat) -> CATransform3D {
        let offset = CGPoint(x: (0.5 - anchorPoint.x) * bounds.width, y: (0.5 - anchorPoint.y) * bounds.height)
        return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(offset.x, offset.y, 0), scale, scale, 1), -offset.x, -offset.y, 0)
    }

    func settingsPop(from scale: CGFloat, stiffness: CGFloat = 420, damping: CGFloat = 16, delay: Double = 0) {
        let pop = CASpringAnimation(keyPath: "transform")
        pop.fromValue = settingsScale(scale)
        pop.toValue = CATransform3DIdentity
        pop.mass = 1
        pop.stiffness = stiffness
        pop.damping = damping
        pop.duration = pop.settlingDuration
        if delay > 0 {
            pop.beginTime = convertTime(CACurrentMediaTime(), from: nil) + delay
            pop.fillMode = .backwards
        }
        add(pop, forKey: "pop")
    }

    func settingsBegin(_ delay: Double) -> CFTimeInterval {
        return convertTime(CACurrentMediaTime(), from: nil) + delay
    }
}

@MainActor
enum SettingsRipple {
    static func emit(in host: CALayer, at center: CGPoint, color: NSColor, from: CGFloat, to: CGFloat, count: Int = 2, duration: Double = 0.7) {
        guard SettingsMotion.enabled else { return }
        for index in 0 ..< count {
            let ring = CAShapeLayer()
            ring.bounds = CGRect(x: 0, y: 0, width: to * 2, height: to * 2)
            ring.position = center
            ring.path = CGPath(ellipseIn: ring.bounds.insetBy(dx: 1, dy: 1), transform: nil)
            ring.fillColor = nil
            ring.strokeColor = color.cgColor
            ring.lineWidth = 1.5
            ring.opacity = 0
            host.addSublayer(ring)
            let start = ring.settingsBegin(Double(index) * 0.14)
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = from / to
            grow.toValue = 1
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 0.75, 0]
            fade.keyTimes = [0, 0.15, 1]
            let group = CAAnimationGroup()
            group.animations = [grow, fade]
            group.duration = duration
            group.beginTime = start
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            CATransaction.begin()
            CATransaction.setCompletionBlock {
                ring.removeFromSuperlayer()
            }
            ring.add(group, forKey: "ripple")
            CATransaction.commit()
        }
    }

    static func burst(in host: CALayer, at center: CGPoint, color: NSColor, count: Int = 12, reach: CGFloat = 26) {
        guard SettingsMotion.enabled else { return }
        for index in 0 ..< count {
            let angle = CGFloat(index) / CGFloat(count) * .pi * 2 + CGFloat(index % 2) * 0.2
            let distance = reach * (index % 2 == 0 ? 1 : 0.68)
            let spark = CALayer()
            spark.bounds = CGRect(x: 0, y: 0, width: 3, height: 3)
            spark.cornerRadius = 1.5
            spark.backgroundColor = color.cgColor
            spark.position = center
            spark.opacity = 0
            host.addSublayer(spark)
            let fly = CABasicAnimation(keyPath: "position")
            fly.fromValue = center
            fly.toValue = CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [1, 1, 0]
            fade.keyTimes = [0, 0.45, 1]
            let shrink = CABasicAnimation(keyPath: "transform.scale")
            shrink.fromValue = 1
            shrink.toValue = 0.3
            let group = CAAnimationGroup()
            group.animations = [fly, fade, shrink]
            group.duration = 0.5
            group.timingFunction = CAMediaTimingFunction(controlPoints: 0.1, 0.7, 0.3, 1)
            CATransaction.begin()
            CATransaction.setCompletionBlock {
                spark.removeFromSuperlayer()
            }
            spark.add(group, forKey: "burst")
            CATransaction.commit()
        }
    }
}

enum SettingsSpin {
    static let turn: Double = 1.5
    static let sweep: Double = 2.5
    static let lead: CGFloat = .pi + 0.58

    static func origin(_ period: Double, now: CFTimeInterval) -> CFTimeInterval {
        return now - now.truncatingRemainder(dividingBy: period)
    }

    static func add(_ animation: CAAnimation, forKey key: String, curve: CAMediaTimingFunctionName, to layer: CALayer) {
        let function = CAMediaTimingFunction(name: curve)
        animation.timingFunction = function
        CATransaction.begin()
        CATransaction.setAnimationTimingFunction(function)
        layer.add(animation, forKey: key)
        CATransaction.commit()
    }

    static func rotate(_ layer: CALayer, period: Double = turn, from: CGFloat = lead) {
        guard layer.animation(forKey: "spin") == nil else { return }
        let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
        rotation.fromValue = from
        rotation.toValue = from + .pi * 2
        rotation.duration = period
        rotation.beginTime = origin(period, now: layer.convertTime(CACurrentMediaTime(), from: nil))
        rotation.repeatCount = .infinity
        rotation.isRemovedOnCompletion = false
        add(rotation, forKey: "spin", curve: .linear, to: layer)
    }

    static func start(_ arc: CAShapeLayer) {
        rotate(arc)
        guard arc.animation(forKey: "sweep") == nil else { return }
        let linear = CAMediaTimingFunction(name: .linear)
        let grow = CABasicAnimation(keyPath: "strokeEnd")
        grow.fromValue = 0
        grow.toValue = 1
        grow.duration = sweep / 2
        grow.fillMode = .forwards
        grow.timingFunction = linear
        let shrink = CABasicAnimation(keyPath: "strokeStart")
        shrink.fromValue = 0
        shrink.toValue = 1
        shrink.beginTime = sweep / 2
        shrink.duration = sweep / 2
        shrink.fillMode = .backwards
        shrink.timingFunction = linear
        let group = CAAnimationGroup()
        group.animations = [grow, shrink]
        group.duration = sweep
        group.beginTime = origin(sweep, now: arc.convertTime(CACurrentMediaTime(), from: nil))
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        add(group, forKey: "sweep", curve: .easeInEaseOut, to: arc)
    }

    static func stop(_ layer: CALayer) {
        layer.removeAnimation(forKey: "spin")
        layer.removeAnimation(forKey: "sweep")
    }
}

final class SettingsSpinnerView: View, SettingsAccessoryUpdating {
    static let check = "checkmark.circle.fill"
    private let rail = CAShapeLayer()
    private let ring = CAShapeLayer()
    private let disc = CALayer()
    private let tick = CAShapeLayer()
    private let image = ImageView(frame: NSMakeRect(0, 0, 20, 20))
    private let side: CGFloat
    private let strong: Bool
    private var done = false
    private var amount: Double?
    private var dressed = ""
    var running = true {
        didSet {
            guard running != oldValue else { return }
            if running {
                spin()
            } else {
                SettingsSpin.stop(ring)
            }
        }
    }

    private var stroke: NSColor {
        return strong ? presentation.colors.text.withAlphaComponent(0.82) : presentation.colors.grayText
    }

    init(side: CGFloat = 16, strong: Bool = false) {
        self.side = side
        self.strong = strong
        super.init(frame: NSMakeRect(0, 0, side, side))
        layer?.masksToBounds = false
        ring.fillColor = nil
        ring.lineCap = .round
        ring.lineWidth = side < 16 ? 1.5 : 2
        ring.strokeColor = stroke.cgColor
        ring.strokeEnd = 0.72
        rail.fillColor = nil
        rail.lineWidth = ring.lineWidth
        rail.opacity = 0
        layer?.addSublayer(rail)
        layer?.addSublayer(ring)
        disc.opacity = 0
        layer?.addSublayer(disc)
        tick.fillColor = nil
        tick.lineCap = .round
        tick.lineJoin = .round
        tick.lineWidth = 1.9
        tick.opacity = 0
        layer?.addSublayer(tick)
        image.isHidden = true
        addSubview(image)
        place()
        spin()
    }

    required init(frame frameRect: NSRect) { fatalError() }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    private func place() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        ring.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        ring.position = center
        let circle = CGMutablePath()
        circle.addArc(center: CGPoint(x: side / 2, y: side / 2), radius: side / 2 - ring.lineWidth / 2 - 0.5, startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: false)
        ring.path = circle
        rail.bounds = ring.bounds
        rail.position = center
        rail.path = circle
        disc.bounds = CGRect(x: 0, y: 0, width: 17, height: 17)
        disc.cornerRadius = 8.5
        disc.position = center
        tick.bounds = CGRect(x: 0, y: 0, width: 20, height: 20)
        tick.position = center
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 6.2, y: 10.4))
        path.addLine(to: CGPoint(x: 8.9, y: 13.1))
        path.addLine(to: CGPoint(x: 13.9, y: 7.2))
        tick.path = path
        image.setFrameOrigin(NSMakePoint(floor((bounds.width - 20) / 2), floor((bounds.height - 20) / 2)))
        CATransaction.commit()
    }

    private func spin() {
        guard running, !done, amount == nil, window != nil else { return }
        SettingsSpin.start(ring)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        spin()
    }

    override func layout() {
        super.layout()
        place()
    }

    func measure(_ value: Double?, animated: Bool) {
        guard !done else { return }
        let previous = amount
        amount = value.map { min(1, max(0.05, $0)) }
        let end = CGFloat(amount ?? 0.72)
        let from = ring.presentation()?.strokeEnd ?? ring.strokeEnd
        let lead = ring.presentation()?.strokeStart ?? ring.strokeStart
        let moves = animated && window != nil && SettingsMotion.enabled
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.strokeEnd = end
        ring.strokeColor = stroke.cgColor
        rail.strokeColor = presentation.colors.text.withAlphaComponent(0.14).cgColor
        rail.opacity = amount == nil ? 0 : 1
        CATransaction.commit()
        if amount != nil, previous == nil {
            let angle = (ring.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat) ?? 0
            SettingsSpin.stop(ring)
            if moves {
                let turn = angle < 0 ? angle + .pi * 2 : angle
                let settle = CABasicAnimation(keyPath: "transform.rotation.z")
                settle.fromValue = turn - .pi * 2
                settle.toValue = 0
                settle.duration = 0.45
                SettingsSpin.add(settle, forKey: "settle", curve: .easeOut, to: ring)
                if lead > 0 {
                    let gather = CABasicAnimation(keyPath: "strokeStart")
                    gather.fromValue = lead
                    gather.toValue = 0
                    gather.duration = 0.35
                    SettingsSpin.add(gather, forKey: "gather", curve: .easeOut, to: ring)
                }
                let show = CABasicAnimation(keyPath: "opacity")
                show.fromValue = 0
                show.toValue = 1
                show.duration = 0.3
                rail.add(show, forKey: "show")
            }
        } else if amount == nil, previous != nil {
            for key in ["settle", "gather", "grow"] {
                ring.removeAnimation(forKey: key)
            }
            spin()
        }
        if moves, amount != nil, from != end {
            let grow = CABasicAnimation(keyPath: "strokeEnd")
            grow.fromValue = from
            grow.toValue = end
            grow.duration = 0.35
            SettingsSpin.add(grow, forKey: "grow", curve: .easeOut, to: ring)
        }
    }

    func update(_ accessory: SettingsAccessory, animated: Bool) -> Bool {
        switch accessory {
        case .spinner:
            if done {
                restart()
            } else {
                tint()
                measure(nil, animated: animated)
            }
            return true
        case let .mark(symbol, color) where symbol == SettingsSpinnerView.check:
            if done {
                dress(color)
            } else {
                finish(color, animated: animated)
            }
            return true
        default:
            return false
        }
    }

    func tint() {
        guard !done else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.strokeColor = stroke.cgColor
        CATransaction.commit()
    }

    private func dress(_ color: NSColor) {
        let mono = SettingsTheme.monochrome
        let ink = mono ? presentation.colors.text : color
        let key = "\(ink.hexString)|\(mono)|\(SettingsTheme.onAccent.hexString)"
        guard key != dressed else { return }
        dressed = key
        image.image = SettingsTheme.mark(SettingsSpinnerView.check, color)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.strokeColor = ink.cgColor
        disc.backgroundColor = ink.cgColor
        tick.strokeColor = (mono ? SettingsTheme.onAccent : NSColor.white).cgColor
        CATransaction.commit()
    }

    private func restart() {
        done = false
        dressed = ""
        amount = nil
        for layer in [ring, rail, disc, tick, image.layer].compactMap({ $0 }) {
            layer.removeAllAnimations()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rail.opacity = 0
        ring.opacity = 1
        ring.strokeEnd = 0.72
        ring.strokeColor = stroke.cgColor
        disc.opacity = 0
        tick.opacity = 0
        CATransaction.commit()
        image.isHidden = true
        setFrameSize(NSMakeSize(side, side))
        place()
        spin()
    }

    private func finish(_ color: NSColor, animated: Bool) {
        done = true
        let reached = ring.presentation()?.strokeEnd ?? ring.strokeEnd
        let lead = ring.presentation()?.strokeStart ?? ring.strokeStart
        let angle = (ring.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat) ?? 0
        SettingsSpin.stop(ring)
        for key in ["grow", "settle", "gather"] {
            ring.removeAnimation(forKey: key)
        }
        setFrameSize(NSMakeSize(20, 20))
        dress(color)
        image.isHidden = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.strokeEnd = 1
        ring.opacity = 0
        rail.opacity = 0
        CATransaction.commit()
        place()
        guard animated, SettingsMotion.enabled, window != nil else { return }
        let total = 0.8
        let close = CABasicAnimation(keyPath: "strokeEnd")
        close.fromValue = reached
        close.toValue = 1
        close.duration = 0.2
        SettingsSpin.add(close, forKey: "close", curve: .easeOut, to: ring)
        if lead > 0 {
            let gather = CABasicAnimation(keyPath: "strokeStart")
            gather.fromValue = lead
            gather.toValue = 0
            gather.duration = 0.2
            SettingsSpin.add(gather, forKey: "gather", curve: .easeOut, to: ring)
        }
        if angle != 0 {
            let coast = CABasicAnimation(keyPath: "transform.rotation.z")
            coast.fromValue = angle
            coast.toValue = angle + 0.9
            coast.duration = 0.4
            SettingsSpin.add(coast, forKey: "settle", curve: .easeOut, to: ring)
        }
        ring.add(SettingsSpinnerView.keyframes([1, 1, 0, 0], [0, 0.34, 0.46, 1], total), forKey: "fade")
        disc.add(SettingsSpinnerView.keyframes([0, 0, 1, 1, 0], [0, 0.2, 0.24, 0.86, 1], total), forKey: "fade")
        disc.settingsPop(from: 0.25, stiffness: 380, damping: 17, delay: 0.17)
        tick.add(SettingsSpinnerView.keyframes([0, 0, 1, 1, 0], [0, 0.4, 0.42, 0.86, 1], total), forKey: "fade")
        let draw = CABasicAnimation(keyPath: "strokeEnd")
        draw.fromValue = 0
        draw.toValue = 1
        draw.duration = 0.24
        draw.beginTime = tick.settingsBegin(0.33)
        draw.fillMode = .backwards
        draw.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.2, 1)
        tick.add(draw, forKey: "draw")
        image.layer?.add(SettingsSpinnerView.keyframes([0, 0, 1], [0, 0.86, 1], total), forKey: "fade")
    }

    private static func keyframes(_ values: [CGFloat], _ times: [NSNumber], _ duration: Double) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = values
        animation.keyTimes = times
        animation.duration = duration
        return animation
    }
}

@MainActor
enum SettingsCheckDraw {
    static func play(_ icon: CALayer, blank: CGImage?) {
        guard SettingsMotion.enabled, let blank, let host = icon.superlayer else { return }
        let base = CALayer()
        base.frame = icon.frame
        base.contents = blank
        host.insertSublayer(base, below: icon)
        let side = icon.bounds.width
        let path = CGMutablePath()
        path.move(to: CGPoint(x: side * 0.29, y: side * 0.52))
        path.addLine(to: CGPoint(x: side * 0.43, y: side * 0.67))
        path.addLine(to: CGPoint(x: side * 0.72, y: side * 0.32))
        let mask = CAShapeLayer()
        mask.frame = icon.bounds
        mask.path = path
        mask.fillColor = nil
        mask.strokeColor = NSColor.white.cgColor
        mask.lineWidth = side * 0.36
        mask.lineCap = .round
        mask.lineJoin = .round
        icon.mask = mask
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            if icon.mask === mask {
                icon.mask = nil
            }
            base.removeFromSuperlayer()
        }
        let draw = CABasicAnimation(keyPath: "strokeEnd")
        draw.fromValue = 0
        draw.toValue = 1
        draw.duration = 0.42
        draw.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
        mask.add(draw, forKey: "draw")
        CATransaction.commit()
        icon.settingsPop(from: 0.7, stiffness: 360, damping: 15)
        base.settingsPop(from: 0.7, stiffness: 360, damping: 15)
    }
}

@MainActor
enum SettingsCascade {
    static func run(_ table: TableView, from offset: CGFloat = 14) {
        guard SettingsMotion.enabled, table.window?.occlusionState.contains(.visible) == true, !table.isHidden else { return }
        var order = 0
        table.enumerateVisibleViews(with: { view in
            guard let layer = view.layer else { return }
            let start = layer.settingsBegin(0.05 + Double(min(order, 12)) * 0.012)
            order += 1
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.15
            fade.beginTime = start
            fade.fillMode = .backwards
            let rise = CASpringAnimation(keyPath: "transform.translation.y")
            rise.fromValue = offset
            rise.toValue = 0
            rise.mass = 1
            rise.stiffness = 380
            rise.damping = 32
            rise.duration = rise.settlingDuration
            rise.beginTime = start
            rise.fillMode = .backwards
            layer.add(fade, forKey: "cascadeFade")
            layer.add(rise, forKey: "cascadeRise")
        })
    }
}

@MainActor
enum SettingsIconFlight {
    static let duration: CFTimeInterval = 0.26
    private static weak var flying: CALayer?

    static func run(in root: NSView, image: CGImage?, from: NSRect, to: NSRect, landed: @escaping () -> Void) -> Bool {
        flying?.removeAllAnimations()
        guard SettingsMotion.enabled, root.window?.occlusionState.contains(.visible) == true, let image, let host = root.layer else { return false }
        let tile = CALayer()
        tile.contents = image
        tile.bounds = CGRect(origin: .zero, size: to.size)
        tile.position = CGPoint(x: to.midX, y: to.midY)
        tile.zPosition = 20
        tile.shadowColor = NSColor.black.cgColor
        tile.shadowOpacity = 0
        tile.shadowRadius = 7
        tile.shadowOffset = CGSize(width: 0, height: 3)
        host.addSublayer(tile)
        flying = tile
        let start = CGPoint(x: from.midX, y: from.midY)
        let end = tile.position
        let path = CGMutablePath()
        path.move(to: start)
        path.addCurve(to: end, control1: CGPoint(x: start.x + (end.x - start.x) * 0.66, y: start.y), control2: CGPoint(x: end.x - (end.x - start.x) * 0.47, y: end.y))
        let fly = CAKeyframeAnimation(keyPath: "position")
        fly.path = path
        fly.calculationMode = .paced
        let size = CABasicAnimation(keyPath: "bounds.size")
        size.fromValue = from.size
        size.toValue = to.size
        let lift = CAKeyframeAnimation(keyPath: "transform.scale")
        lift.values = [1, 1.24, 1.1]
        lift.keyTimes = [0, 0.5, 1]
        let shade = CAKeyframeAnimation(keyPath: "shadowOpacity")
        shade.values = [0, 0.45, 0]
        shade.keyTimes = [0, 0.5, 1]
        let group = CAAnimationGroup()
        group.animations = [fly, size, lift, shade]
        group.duration = duration
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.35, 0, 0.25, 1)
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            tile.removeFromSuperlayer()
            landed()
        }
        tile.add(group, forKey: "flight")
        CATransaction.commit()
        return true
    }
}

private final class SettingsCardOverlay: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }
}

@MainActor
enum SettingsCardEffect {
    private static let margin: CGFloat = 12

    private static func overlay(_ table: TableView, _ rows: [AnyHashable]) -> (NSView, CGPath, CGRect)? {
        guard SettingsMotion.enabled, table.window?.occlusionState.contains(.visible) == true, let document = table.documentView else { return nil }
        var union: NSRect?
        for id in rows {
            guard let item = table.item(stableId: id) else { continue }
            let rect = table.rectOf(item: item)
            union = union.map { $0.union(rect) } ?? rect
        }
        guard let union, union.height > 0 else { return nil }
        let card = union.insetBy(dx: SettingsTheme.inset(union.width), dy: 0)
        let view = SettingsCardOverlay(frame: card.insetBy(dx: -margin, dy: -margin))
        document.addSubview(view)
        let box = CGRect(x: margin, y: margin, width: card.width, height: card.height)
        return (view, CGPath(roundedRect: box.insetBy(dx: 1, dy: 1), cornerWidth: 9, cornerHeight: 9, transform: nil), box)
    }

    static func sweep(_ table: TableView, rows: [AnyHashable], colors: [NSColor]) {
        guard let (view, outline, _) = overlay(table, rows), let host = view.layer, let first = colors.first else { return }
        let duration = 0.95
        let lag = 0.3
        func stroke(_ width: CGFloat) -> CAShapeLayer {
            let shape = CAShapeLayer()
            shape.frame = host.bounds
            shape.path = outline
            shape.fillColor = nil
            shape.strokeColor = NSColor.white.cgColor
            shape.lineWidth = width
            shape.lineCap = .round
            shape.strokeStart = 1
            shape.strokeEnd = 1
            let head = CABasicAnimation(keyPath: "strokeEnd")
            head.fromValue = 0
            head.toValue = 1
            head.duration = duration
            head.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.3, 1)
            let tail = CABasicAnimation(keyPath: "strokeStart")
            tail.fromValue = 0
            tail.toValue = 1
            tail.duration = duration
            tail.beginTime = shape.settingsBegin(lag)
            tail.fillMode = .backwards
            tail.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.3, 1)
            shape.add(head, forKey: "head")
            shape.add(tail, forKey: "tail")
            return shape
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            view.removeFromSuperview()
        }
        let glow = stroke(5)
        glow.strokeColor = first.withAlphaComponent(0.35).cgColor
        glow.shadowColor = first.cgColor
        glow.shadowOpacity = 0.9
        glow.shadowRadius = 6
        glow.shadowOffset = .zero
        host.addSublayer(glow)
        let gradient = CAGradientLayer()
        gradient.frame = host.bounds
        gradient.colors = (colors.count > 1 ? colors : [first, first]).map(\.cgColor)
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        gradient.mask = stroke(2)
        host.addSublayer(gradient)
        let hold = CABasicAnimation(keyPath: "opacity")
        hold.fromValue = 1
        hold.toValue = 1
        hold.duration = duration + lag
        host.add(hold, forKey: "hold")
        CATransaction.commit()
    }

    static func clamp(_ table: TableView, rows: [AnyHashable], color: NSColor) {
        guard let (view, outline, box) = overlay(table, rows), let host = view.layer else { return }
        let border = CAShapeLayer()
        border.bounds = host.bounds
        border.position = CGPoint(x: box.midX, y: box.midY)
        border.path = outline
        border.fillColor = nil
        border.strokeColor = color.cgColor
        border.lineWidth = 2
        border.opacity = 0
        host.addSublayer(border)
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            view.removeFromSuperview()
        }
        let grip = CASpringAnimation(keyPath: "transform.scale")
        grip.fromValue = 1.09
        grip.toValue = 1
        grip.mass = 1
        grip.stiffness = 520
        grip.damping = 17
        grip.duration = grip.settlingDuration
        border.add(grip, forKey: "grip")
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.1, 0.72, 1]
        fade.duration = 1.4
        border.add(fade, forKey: "fade")
        CATransaction.commit()
    }
}

final class SettingsSheen {
    private let clip = CALayer()
    private let band = CAGradientLayer()
    private let period: Double
    private let sweep: Double
    private var width: CGFloat = 0

    init(ink: NSColor, period: Double = 2.6, sweep: Double = 0.9) {
        self.period = period
        self.sweep = sweep
        clip.masksToBounds = true
        clip.zPosition = 1
        let light = (ink.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 1) > 0.55
        let shine = light ? NSColor.white.withAlphaComponent(0.42) : NSColor.black.withAlphaComponent(0.2)
        band.colors = [shine.withAlphaComponent(0).cgColor, shine.cgColor, shine.withAlphaComponent(0).cgColor]
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        clip.addSublayer(band)
    }

    func attach(to host: CALayer?) {
        guard clip.superlayer == nil else { return }
        host?.addSublayer(clip)
    }

    func detach() {
        band.removeAllAnimations()
        clip.removeFromSuperlayer()
        width = 0
    }

    func place(_ frame: CGRect, radius: CGFloat, travel: CGFloat? = nil, running: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clip.frame = frame
        clip.cornerRadius = radius
        let reach = travel ?? frame.width
        let size = CGSize(width: max(36, min(90, reach * 0.4)), height: frame.height)
        band.bounds = CGRect(origin: .zero, size: size)
        band.position = CGPoint(x: -size.width, y: frame.height / 2)
        CATransaction.commit()
        guard running, SettingsMotion.enabled, reach > 0 else {
            band.removeAllAnimations()
            width = 0
            return
        }
        guard width != reach || band.animation(forKey: "sheen") == nil else { return }
        width = reach
        let slide = CABasicAnimation(keyPath: "position.x")
        slide.fromValue = -size.width
        slide.toValue = reach + size.width
        slide.duration = sweep
        slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        let group = CAAnimationGroup()
        group.animations = [slide]
        group.duration = period
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        SettingsSpin.add(group, forKey: "sheen", curve: .linear, to: band)
    }
}

final class SettingsStreamText: View {
    private static let soft: CGFloat = 26
    private let front = TextView()
    private let back = TextView()
    private let cover = CALayer()
    private let solid = CALayer()
    private let edge = CAGradientLayer()
    private let rest = CALayer()
    private var text = ""
    private var token = 0
    private(set) var revealing = false

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        front.userInteractionEnabled = false
        back.userInteractionEnabled = false
        front.isSelectable = false
        back.isSelectable = false
        back.isHidden = true
        addSubview(back)
        addSubview(front)
        solid.backgroundColor = NSColor.black.cgColor
        solid.anchorPoint = CGPoint(x: 0, y: 0)
        edge.colors = [NSColor.black.cgColor, NSColor.black.withAlphaComponent(0).cgColor]
        edge.startPoint = CGPoint(x: 0, y: 0.5)
        edge.endPoint = CGPoint(x: 1, y: 0.5)
        edge.anchorPoint = CGPoint(x: 0, y: 0)
        cover.addSublayer(solid)
        cover.addSublayer(edge)
        rest.backgroundColor = NSColor.black.cgColor
        rest.actions = ["bounds": NSNull(), "position": NSNull()]
    }

    required init?(coder: NSCoder) { fatalError() }

    private func offset(_ layout: TextViewLayout, _ index: Int) -> CGFloat {
        guard let line = layout.lines.first else { return 0 }
        return line.frame.minX + CTLineGetOffsetForStringIndex(line.line, index, nil)
    }

    private static func shared(_ old: [UInt16], _ new: [UInt16]) -> Int {
        var count = 0
        while count < old.count, count < new.count, old[count] == new[count] {
            count += 1
        }
        return count
    }

    private static func counts(_ unit: UInt16) -> Bool {
        return (unit >= 48 && unit <= 57) || unit == 46 || unit == 44 || unit == 58 || (unit >= 0x660 && unit <= 0x669) || (unit >= 0x6F0 && unit <= 0x6F9)
    }

    private static func outline(_ text: String) -> [UInt16] {
        var result: [UInt16] = []
        var inside = false
        for unit in text.utf16 {
            let numeric = counts(unit)
            if !numeric {
                result.append(unit)
            } else if !inside {
                result.append(0)
            }
            inside = numeric
        }
        return result
    }

    static func ticks(_ old: String, _ new: String) -> Bool {
        return old != new && outline(old) == outline(new)
    }

    static func entry(_ old: String, _ new: String) -> Int {
        let a = Array(old.utf16)
        let b = Array(new.utf16)
        var at = shared(a, b)
        guard at < a.count else { return at }
        while at > 0, b[at - 1] != 32 {
            at -= 1
        }
        return at
    }

    func update(_ layout: TextViewLayout, animated: Bool) {
        let next = layout.attributedString.string
        let previous = text
        let old = front.textLayout
        text = next
        setFrameSize(layout.layoutSize)
        guard animated, previous != next, let old, window != nil, SettingsMotion.enabled else {
            if previous != next || !revealing {
                finish()
            }
            front.update(layout)
            return
        }
        if !revealing, SettingsStreamText.ticks(previous, next) {
            SettingsMotion.fade(self, duration: 0.14)
            front.update(layout)
            return
        }
        token += 1
        let run = token
        let size = layout.layoutSize
        let width = size.width
        let height = max(size.height, old.layoutSize.height) + 4
        let single = layout.lines.count <= 1 && old.lines.count <= 1
        var start = single ? offset(layout, SettingsStreamText.entry(previous, next)) : 0
        var wait = 0.13
        if revealing {
            start = min(start, solid.presentation()?.bounds.width ?? solid.bounds.width)
            back.isHidden = true
            edge.removeAnimation(forKey: "show")
            wait = 0
        } else {
            back.update(old)
            back.isHidden = false
            back.layer?.removeAllAnimations()
            back.layer?.opacity = 0
            rest.frame = CGRect(x: start, y: -2, width: max(old.layoutSize.width, width) - start + 60, height: height)
            back.layer?.mask = rest
            let leave = CABasicAnimation(keyPath: "opacity")
            leave.fromValue = 1
            leave.toValue = 0
            leave.duration = 0.12
            leave.timingFunction = CAMediaTimingFunction(name: .easeOut)
            back.layer?.add(leave, forKey: "leave")
        }
        front.update(layout)
        let end = width + SettingsStreamText.soft
        let distance = max(0, end - start)
        let duration = min(0.5, max(0.22, Double(distance) / 420))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cover.frame = CGRect(x: 0, y: -2, width: end, height: height)
        solid.bounds = CGRect(x: 0, y: 0, width: end, height: height)
        solid.position = .zero
        edge.bounds = CGRect(x: 0, y: 0, width: SettingsStreamText.soft, height: height)
        edge.position = CGPoint(x: end, y: 0)
        edge.opacity = 1
        front.layer?.mask = cover
        CATransaction.commit()
        let curve = CAMediaTimingFunction(controlPoints: 0.3, 0.1, 0.4, 1)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.token == run else { return }
            self.finish()
        }
        let begin = CACurrentMediaTime() + wait
        let grow = CABasicAnimation(keyPath: "bounds.size.width")
        grow.fromValue = start
        grow.toValue = end
        grow.duration = duration
        grow.beginTime = begin
        grow.fillMode = .backwards
        grow.timingFunction = curve
        solid.add(grow, forKey: "grow")
        let slide = CABasicAnimation(keyPath: "position.x")
        slide.fromValue = start
        slide.toValue = end
        slide.duration = duration
        slide.beginTime = begin
        slide.fillMode = .backwards
        slide.timingFunction = curve
        edge.add(slide, forKey: "slide")
        if wait > 0 {
            let show = CABasicAnimation(keyPath: "opacity")
            show.fromValue = 0
            show.toValue = 1
            show.duration = 0.06
            show.beginTime = begin
            show.fillMode = .backwards
            edge.add(show, forKey: "show")
        }
        CATransaction.commit()
        revealing = true
    }

    private func finish() {
        revealing = false
        solid.removeAllAnimations()
        edge.removeAllAnimations()
        front.layer?.mask = nil
        back.layer?.mask = nil
        back.isHidden = true
    }

    override func layout() {
        super.layout()
        front.setFrameOrigin(.zero)
        back.setFrameOrigin(.zero)
    }
}
