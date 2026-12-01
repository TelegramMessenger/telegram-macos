import AppKit
import QuartzCore
import TGUIKit

private final class SettingsPressTileView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
final class SettingsPressTile {
    private static let inset = CGSize(width: 5, height: 3)
    private static let radius: CGFloat = 9
    private static let hold: Double = 0.1

    private var view: SettingsPressTileView?
    private let container = CALayer()
    private let body = CAGradientLayer()
    private let glow = CAGradientLayer()
    private let rim = CAGradientLayer()
    private let stroke = CAShapeLayer()
    private weak var content: CALayer?
    private var full = CGRect.zero
    private var generation = 0
    private var presses = 0
    private var downAt: CFTimeInterval = 0
    private var touchedAt: CFTimeInterval = 0
    private(set) var isDown = false

    var lost: (() -> Void)?

    init() {
        let still: [String: CAAction] = ["bounds": NSNull(), "position": NSNull(), "colors": NSNull(), "opacity": NSNull(), "transform": NSNull(), "path": NSNull()]
        for layer in [container, body, glow, rim, stroke] {
            layer.actions = still
        }
        container.opacity = 0
        body.masksToBounds = true
        body.cornerCurve = .continuous
        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        glow.locations = [0, 0.45, 1]
        rim.startPoint = CGPoint(x: 0.32, y: 0)
        rim.endPoint = CGPoint(x: 0.68, y: 1)
        rim.locations = [0, 0.3, 0.7, 1]
        stroke.fillColor = nil
        stroke.strokeColor = NSColor.black.cgColor
        stroke.lineWidth = 1
        rim.mask = stroke
        body.addSublayer(glow)
        container.addSublayer(body)
        container.addSublayer(rim)
    }

    private var rect: CGRect {
        return full.insetBy(dx: min(SettingsPressTile.inset.width, full.width * 0.1), dy: min(SettingsPressTile.inset.height, full.height * 0.12))
    }

    private var far: CATransform3D {
        let rect = rect
        guard rect.width > 0, rect.height > 0 else { return CATransform3DIdentity }
        return CATransform3DMakeScale(full.width / rect.width, full.height / rect.height, 1)
    }

    private var squeeze: CGFloat {
        return full.width > 0 ? rect.width / full.width : 1
    }

    func press(in host: NSView, below sibling: NSView, frame: CGRect, content: CALayer?, at point: CGPoint, ink: NSColor) {
        generation += 1
        full = frame
        self.content = content
        let view = self.view ?? SettingsPressTileView(frame: rect)
        self.view = view
        if view.superview !== host {
            host.addSubview(view, positioned: .below, relativeTo: sibling)
        }
        if container.superlayer !== view.layer {
            view.layer?.addSublayer(container)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place()
        paint(ink)
        aim(point)
        if !isDown, container.animation(forKey: "opacity") == nil {
            container.transform = SettingsMotion.enabled ? far : CATransform3DIdentity
        }
        CATransaction.commit()
        guard !isDown else { return }
        isDown = true
        downAt = CACurrentMediaTime()
        touchedAt = downAt
        presses += 1
        watch(presses)
        move(down: true, bloom: false)
    }

    private func watch(_ press: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.isDown, self.presses == press else { return }
            if CACurrentMediaTime() - self.touchedAt > 0.4, NSEvent.pressedMouseButtons & 1 == 0 {
                self.lost?()
            } else {
                self.watch(press)
            }
        }
    }

    func track(_ point: CGPoint) {
        guard isDown else { return }
        touchedAt = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        aim(point)
        CATransaction.commit()
    }

    func resize(_ frame: CGRect) {
        guard frame != full, view?.superview != nil else { return }
        full = frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place()
        if isDown, SettingsMotion.enabled, let content {
            content.sublayerTransform = content.settingsScale(squeeze)
        }
        CATransaction.commit()
    }

    func release(bloom: Bool) {
        guard isDown else { return }
        isDown = false
        generation += 1
        let token = generation
        let wait = SettingsPressTile.hold - (CACurrentMediaTime() - downAt)
        guard wait > 0.005 else {
            move(down: false, bloom: bloom)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.generation == token else { return }
            self.move(down: false, bloom: bloom)
        }
    }

    func reset() {
        generation += 1
        isDown = false
        container.removeAllAnimations()
        glow.removeAllAnimations()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.opacity = 0
        if let content {
            content.removeAnimation(forKey: "squeeze")
            content.sublayerTransform = CATransform3DIdentity
        }
        CATransaction.commit()
        view?.removeFromSuperview()
    }

    private func place() {
        let rect = rect
        view?.frame = rect
        let bounds = CGRect(origin: .zero, size: rect.size)
        container.bounds = bounds
        container.position = CGPoint(x: bounds.midX, y: bounds.midY)
        body.frame = bounds
        body.cornerRadius = min(SettingsPressTile.radius, bounds.height / 2)
        rim.frame = bounds
        stroke.frame = bounds
        stroke.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: max(0, body.cornerRadius - 0.5), cornerHeight: max(0, body.cornerRadius - 0.5), transform: nil)
        let reach = max(110, bounds.height * 1.9)
        glow.bounds = CGRect(x: 0, y: 0, width: reach * 2, height: reach * 2)
    }

    static func glass(_ ink: NSColor) -> (body: [CGColor], glow: [CGColor], rim: [CGColor]) {
        let white = NSColor.white
        if presentation.colors.isDark {
            return ([ink.withAlphaComponent(0.105).cgColor, ink.withAlphaComponent(0.06).cgColor], [white.withAlphaComponent(0.15).cgColor, white.withAlphaComponent(0.05).cgColor, white.withAlphaComponent(0).cgColor], [white.withAlphaComponent(0.52).cgColor, white.withAlphaComponent(0.17).cgColor, white.withAlphaComponent(0.05).cgColor, white.withAlphaComponent(0.22).cgColor])
        }
        return ([ink.withAlphaComponent(0.04).cgColor, ink.withAlphaComponent(0.078).cgColor], [white.withAlphaComponent(0.75).cgColor, white.withAlphaComponent(0.26).cgColor, white.withAlphaComponent(0).cgColor], [white.cgColor, white.withAlphaComponent(0.6).cgColor, ink.withAlphaComponent(0.06).cgColor, ink.withAlphaComponent(0.17).cgColor])
    }

    private func paint(_ ink: NSColor) {
        let glass = SettingsPressTile.glass(ink)
        body.colors = glass.body
        glow.colors = glass.glow
        rim.colors = glass.rim
    }

    private func aim(_ point: CGPoint) {
        let rect = rect
        glow.position = CGPoint(x: min(max(point.x - rect.minX, 0), rect.width), y: min(max(point.y - rect.minY, 0), rect.height))
    }

    private func move(down: Bool, bloom: Bool) {
        let token = generation
        let moving = SettingsMotion.enabled
        let shape = moving ? (down ? CATransform3DIdentity : far) : CATransform3DIdentity
        let seen = container.presentation() ?? container
        let stiffness: CGFloat = down ? 620 : 400
        let damping: CGFloat = down ? 34 : 21
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, !down, self.generation == token, !self.isDown else { return }
            self.view?.removeFromSuperview()
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = seen.opacity
        fade.toValue = down ? 1 : 0
        fade.duration = down ? 0.11 : 0.2
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        container.opacity = down ? 1 : 0
        container.add(fade, forKey: "opacity")
        if moving {
            SettingsPressTile.spring(container, "transform", from: seen.transform, to: shape, stiffness: stiffness, damping: down ? damping : 40, key: "shape")
        }
        container.transform = shape
        if let content {
            let target = moving && down ? content.settingsScale(squeeze) : CATransform3DIdentity
            if moving {
                SettingsPressTile.spring(content, "sublayerTransform", from: (content.presentation() ?? content).sublayerTransform, to: target, stiffness: stiffness, damping: damping, key: "squeeze")
            }
            content.sublayerTransform = target
        }
        if bloom, moving {
            let swell = CABasicAnimation(keyPath: "transform.scale")
            swell.fromValue = 1
            swell.toValue = 1.9
            swell.duration = 0.34
            swell.timingFunction = CAMediaTimingFunction(name: .easeOut)
            glow.add(swell, forKey: "bloom")
        } else if down {
            glow.removeAnimation(forKey: "bloom")
        }
        CATransaction.commit()
    }

    private static func spring(_ layer: CALayer, _ path: String, from: CATransform3D, to: CATransform3D, stiffness: CGFloat, damping: CGFloat, key: String) {
        let animation = CASpringAnimation(keyPath: path)
        animation.fromValue = from
        animation.toValue = to
        animation.mass = 1
        animation.stiffness = stiffness
        animation.damping = damping
        animation.duration = animation.settlingDuration
        layer.add(animation, forKey: key)
    }
}

@MainActor
enum SettingsExpandGlow {
    private struct Arm {
        weak var table: TableView?
        let id: AnyHashable
        let point: CGPoint
        let ink: NSColor
        let at: CFTimeInterval
    }

    struct Plan: Equatable {
        let old: Int
        let new: Int
        let opened: Int
        let closed: Int
    }

    private static var armed: Arm?
    private static weak var overlay: NSView?
    private static let patience: CFTimeInterval = 0.5
    private static let radius: CGFloat = 9
    static let level: CGFloat = 60

    static func arm(_ table: TableView?, id: AnyHashable, at point: CGPoint, ink: NSColor) {
        guard SettingsMotion.enabled, let table else { return }
        armed = Arm(table: table, id: id, point: point, ink: ink, at: CACurrentMediaTime())
    }

    static func drop(_ table: TableView, overlay removes: Bool) {
        if armed?.table === table {
            armed = nil
        }
        if removes, let overlay, overlay.superview === table.documentView {
            overlay.removeFromSuperview()
        }
    }

    static func plan(id: AnyHashable, previous: [AnyHashable], next: [AnyHashable], deleted: [Int], inserted: [Int]) -> Plan? {
        guard let old = previous.firstIndex(of: id), let new = next.firstIndex(of: id) else { return nil }
        var opened = 0
        while inserted.contains(new + opened + 1) {
            opened += 1
        }
        var closed = 0
        while deleted.contains(old + closed + 1) {
            closed += 1
        }
        guard (opened > 0) != (closed > 0) else { return nil }
        return Plan(old: old, new: new, opened: opened, closed: closed)
    }

    static func extent(_ run: [SettingsPosition?]) -> Int {
        var count = 0
        while count + 1 < run.count, let here = run[count], !here.roundsBottom, run[count + 1] != nil {
            count += 1
        }
        return count
    }

    static func begin(_ table: TableView, previous: [AnyHashable], next: [AnyHashable], deleted: [Int], inserted: [Int]) -> (() -> Void)? {
        guard let arm = armed, arm.table === table else { return nil }
        guard CACurrentMediaTime() - arm.at < patience else {
            armed = nil
            return nil
        }
        guard let document = table.documentView, let plan = plan(id: arm.id, previous: previous, next: next, deleted: deleted, inserted: inserted) else { return nil }
        armed = nil
        let closed = card(table, from: plan.old, limit: plan.closed)
        guard plan.closed == 0 || closed > 0 else { return nil }
        let start = span(table, from: plan.old, extra: closed)
        return {
            let opened = card(table, from: plan.new, limit: plan.opened)
            guard plan.opened == 0 || opened > 0 else { return }
            let end = span(table, from: plan.new, extra: opened)
            guard start.height > 0, end.height > 0 else { return }
            play(document, from: start, to: end, point: arm.point, ink: arm.ink, opening: plan.opened > 0)
        }
    }

    private static func card(_ table: TableView, from index: Int, limit: Int) -> Int {
        guard limit > 0 else { return 0 }
        return extent((0 ... limit).map { offset in
            index + offset < table.count ? (table.item(at: index + offset) as? SettingsRowItem)?.position : nil
        })
    }

    private static func span(_ table: TableView, from index: Int, extra: Int) -> CGRect {
        var rect = table.rectOf(index: index)
        for offset in 0 ..< extra {
            rect = rect.union(table.rectOf(index: index + offset + 1))
        }
        return rect.insetBy(dx: SettingsTheme.inset(rect.width), dy: 0)
    }

    private static func outline(_ size: CGSize) -> CGPath {
        let box = CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)
        let corner = max(0, min(radius, size.height / 2) - 0.5)
        return CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil)
    }

    private static func play(_ document: NSView, from start: CGRect, to end: CGRect, point: CGPoint, ink: NSColor, opening: Bool) {
        let frame = start.union(end)
        let view = SettingsPressTileView(frame: frame)
        overlay?.removeFromSuperview()
        overlay = view
        document.addSubview(view)
        guard let host = view.layer else { return }
        host.zPosition = level
        let from = start.offsetBy(dx: -frame.minX, dy: -frame.minY)
        let to = end.offsetBy(dx: -frame.minX, dy: -frame.minY)
        let glass = SettingsPressTile.glass(ink)
        let body = CAGradientLayer()
        let glow = CAGradientLayer()
        let rim = CAGradientLayer()
        let stroke = CAShapeLayer()
        body.masksToBounds = true
        body.cornerCurve = .continuous
        body.cornerRadius = radius
        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        let reach = max(110, max(from.height, to.height) * 1.2)
        let span = presentation.colors.isDark ? reach : reach + frame.width + frame.height
        if presentation.colors.isDark {
            body.colors = glass.body
            glow.colors = glass.glow
            glow.locations = [0, 0.45, 1]
        } else {
            glow.colors = [0.015, 0.046, 0.066, 0.066].map { ink.withAlphaComponent($0).cgColor }
            glow.locations = [0, NSNumber(value: Double(0.45 * reach / span)), NSNumber(value: Double(reach / span)), 1]
        }
        rim.colors = glass.rim
        rim.startPoint = CGPoint(x: 0.32, y: 0)
        rim.endPoint = CGPoint(x: 0.68, y: 1)
        rim.locations = [0, 0.3, 0.7, 1]
        stroke.fillColor = nil
        stroke.strokeColor = NSColor.black.cgColor
        stroke.lineWidth = 1
        rim.mask = stroke
        body.addSublayer(glow)
        host.addSublayer(body)
        host.addSublayer(rim)
        let duration: CFTimeInterval = SettingsMotion.duration
        let drift: CFTimeInterval = opening ? 0.55 : 0.3
        let life: CFTimeInterval = opening ? 0.8 : 0.5
        let curve = CAMediaTimingFunction(name: .easeOut)
        let soft = CAMediaTimingFunction(controlPoints: 0.22, 0.9, 0.3, 1)
        let press = CGPoint(x: min(max(point.x - frame.minX, 0), frame.width), y: min(max(point.y - frame.minY, 0), frame.height))
        let wide = opening ? to : from
        let narrow = opening ? from : to
        let rest = CGPoint(x: press.x - wide.minX, y: min(wide.height - 12, narrow.height + (wide.height - narrow.height) * 0.55))
        let touch = CGPoint(x: press.x - narrow.minX, y: press.y - narrow.minY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock {
            view.removeFromSuperview()
        }
        for layer in [body, rim] {
            layer.bounds = CGRect(origin: .zero, size: to.size)
            layer.position = CGPoint(x: to.midX, y: to.midY)
            let size = CABasicAnimation(keyPath: "bounds")
            size.fromValue = CGRect(origin: .zero, size: from.size)
            size.toValue = CGRect(origin: .zero, size: to.size)
            let place = CABasicAnimation(keyPath: "position")
            place.fromValue = CGPoint(x: from.midX, y: from.midY)
            place.toValue = CGPoint(x: to.midX, y: to.midY)
            for animation in [size, place] {
                animation.duration = duration
                animation.timingFunction = curve
            }
            layer.add(size, forKey: "size")
            layer.add(place, forKey: "place")
        }
        stroke.path = outline(to.size)
        let shape = CABasicAnimation(keyPath: "path")
        shape.fromValue = outline(from.size)
        shape.toValue = outline(to.size)
        shape.duration = duration
        shape.timingFunction = curve
        stroke.add(shape, forKey: "shape")
        glow.bounds = CGRect(x: 0, y: 0, width: span * 2, height: span * 2)
        glow.position = opening ? rest : touch
        let glide = CABasicAnimation(keyPath: "position")
        glide.fromValue = opening ? touch : rest
        glide.toValue = opening ? rest : touch
        glide.duration = drift
        glide.timingFunction = soft
        glow.add(glide, forKey: "glide")
        let swell = CABasicAnimation(keyPath: "transform.scale")
        swell.fromValue = opening ? 1 : 1.6
        swell.toValue = opening ? 1.6 : 1
        swell.duration = drift
        swell.timingFunction = soft
        glow.transform = CATransform3DMakeScale(opening ? 1.6 : 1, opening ? 1.6 : 1, 1)
        glow.add(swell, forKey: "swell")
        host.opacity = 0
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = opening ? [0, 0.14, 0.5, 1] : [0, 0.2, 0.5, 1]
        fade.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeIn)]
        fade.duration = life
        host.add(fade, forKey: "life")
        CATransaction.commit()
    }
}

@MainActor
final class SettingsPressGlass {
    private static let hold: Double = 0.1

    private let box = CALayer()
    private let glow = CAGradientLayer()
    private let rim = CAGradientLayer()
    private let stroke = CAShapeLayer()
    private weak var view: NSView?
    private var depth: CGFloat = 0.95
    private var generation = 0
    private var presses = 0
    private var downAt: CFTimeInterval = 0
    private(set) var isDown = false

    init() {
        let still: [String: CAAction] = ["bounds": NSNull(), "position": NSNull(), "colors": NSNull(), "opacity": NSNull(), "transform": NSNull(), "path": NSNull(), "cornerRadius": NSNull()]
        for layer in [box, glow, rim, stroke] {
            layer.actions = still
        }
        box.opacity = 0
        box.masksToBounds = true
        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        glow.locations = [0, 0.45, 1]
        rim.startPoint = CGPoint(x: 0.32, y: 0)
        rim.endPoint = CGPoint(x: 0.68, y: 1)
        rim.locations = [0, 0.3, 0.7, 1]
        stroke.fillColor = nil
        stroke.strokeColor = NSColor.black.cgColor
        stroke.lineWidth = 1
        rim.mask = stroke
        box.addSublayer(glow)
        box.addSublayer(rim)
    }

    func press(_ view: NSView, radius: CGFloat, accent: Bool, depth: CGFloat = 0.95) {
        guard let layer = view.layer else { return }
        self.view = view
        self.depth = depth
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if box.superlayer !== layer {
            layer.addSublayer(box)
        }
        let bounds = view.bounds
        let corner = min(radius, bounds.height / 2)
        box.frame = bounds
        box.cornerRadius = corner
        rim.frame = bounds
        stroke.frame = bounds
        stroke.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: max(0, corner - 0.5), cornerHeight: max(0, corner - 0.5), transform: nil)
        let reach = max(54, bounds.height * 2.2)
        glow.bounds = CGRect(x: 0, y: 0, width: reach * 2, height: reach * 2)
        paint(accent)
        if let window = view.window {
            aim(view.convert(window.mouseLocationOutsideOfEventStream, from: nil))
        }
        CATransaction.commit()
        guard !isDown else { return }
        isDown = true
        generation += 1
        presses += 1
        downAt = CACurrentMediaTime()
        watch(presses)
        move(true)
    }

    func track(_ point: CGPoint) {
        guard isDown else { return }
        aim(point)
    }

    func release() {
        guard isDown else { return }
        isDown = false
        generation += 1
        let token = generation
        let wait = SettingsPressGlass.hold - (CACurrentMediaTime() - downAt)
        guard wait > 0.005 else {
            move(false)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.generation == token else { return }
            self.move(false)
        }
    }

    private func watch(_ press: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.isDown, self.presses == press else { return }
            if NSEvent.pressedMouseButtons & 1 == 0 {
                self.release()
            } else {
                self.watch(press)
            }
        }
    }

    private func paint(_ accent: Bool) {
        let white = NSColor.white
        if accent {
            let ink = SettingsTheme.onAccent
            glow.colors = [ink.withAlphaComponent(0.2).cgColor, ink.withAlphaComponent(0.07).cgColor, ink.withAlphaComponent(0).cgColor]
            rim.colors = [ink.withAlphaComponent(0.55).cgColor, ink.withAlphaComponent(0.2).cgColor, ink.withAlphaComponent(0.07).cgColor, ink.withAlphaComponent(0.26).cgColor]
        } else if presentation.colors.isDark {
            glow.colors = [white.withAlphaComponent(0.17).cgColor, white.withAlphaComponent(0.06).cgColor, white.withAlphaComponent(0).cgColor]
            rim.colors = [white.withAlphaComponent(0.52).cgColor, white.withAlphaComponent(0.17).cgColor, white.withAlphaComponent(0.05).cgColor, white.withAlphaComponent(0.22).cgColor]
        } else {
            let ink = presentation.colors.text
            glow.colors = [white.withAlphaComponent(0.8).cgColor, white.withAlphaComponent(0.28).cgColor, white.withAlphaComponent(0).cgColor]
            rim.colors = [white.cgColor, white.withAlphaComponent(0.6).cgColor, ink.withAlphaComponent(0.06).cgColor, ink.withAlphaComponent(0.17).cgColor]
        }
    }

    private func aim(_ point: CGPoint) {
        glow.position = CGPoint(x: min(max(point.x, 0), box.bounds.width), y: min(max(point.y, 0), box.bounds.height))
    }

    private func move(_ down: Bool) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = (box.presentation() ?? box).opacity
        fade.toValue = down ? 1 : 0
        fade.duration = down ? 0.11 : 0.22
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        box.opacity = down ? 1 : 0
        box.add(fade, forKey: "opacity")
        guard SettingsMotion.enabled, let layer = view?.layer else { return }
        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = (layer.presentation() ?? layer).transform
        spring.toValue = down ? layer.settingsScale(depth) : CATransform3DIdentity
        spring.mass = 1
        spring.stiffness = down ? 620 : 400
        spring.damping = down ? 34 : 19
        spring.duration = spring.settlingDuration
        if down {
            spring.fillMode = .forwards
            spring.isRemovedOnCompletion = false
        }
        layer.add(spring, forKey: "settingsPress")
    }
}

class SettingsPressControl: Control {
    private var glass: SettingsPressGlass?
    var accent = false
    var radius: CGFloat = 13

    override func stateDidUpdate(_ state: ControlState) {
        super.stateDidUpdate(state)
        if state == .Highlight, isEnabled {
            let glass = self.glass ?? SettingsPressGlass()
            self.glass = glass
            glass.press(self, radius: radius, accent: accent)
        } else {
            glass?.release()
        }
    }
}
