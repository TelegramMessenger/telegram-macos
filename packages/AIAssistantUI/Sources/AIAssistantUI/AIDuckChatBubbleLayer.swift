import Foundation
import AppKit
import QuartzCore
import CoreGraphics
import CoreText
import TGUIKit

struct AIDuckFlightState {
    private(set) var counter = 0
    private(set) var active: Int?

    var flying: Bool {
        return active != nil
    }

    mutating func begin() -> Int {
        counter += 1
        active = counter
        return counter
    }

    mutating func end(_ token: Int) {
        if active == token {
            active = nil
        }
    }

    mutating func cancel() {
        active = nil
    }
}

final class AIDuckChatBubbleRenderer {
    let back = CALayer()
    let front = CALayer()
    private let film = CAGradientLayer()
    private let filmMask = CAShapeLayer()
    private let sheen = CAGradientLayer()
    private let sheenMask = CAShapeLayer()
    private let rim = CAShapeLayer()
    private let glint = CAGradientLayer()
    private let glintSmall = CAGradientLayer()
    private var avatars: [Int64: CALayer] = [:]
    private var images: [Int64: CGImage] = [:]
    struct Flight {
        let from: CGRect
        let target: () -> CGRect?
        var last: CGRect
        let start: CFTimeInterval
        let duration: Double
        let holds: Bool
        var steady: Int
        var landed: CFTimeInterval?
        var completion: (() -> Void)?
    }

    private var flights: [Int64: Flight] = [:]

    struct Morph {
        let opening: Bool
        let capsule: () -> CGRect?
        var lastCapsule: CGRect
        var carried: CGRect?
        var center: CGPoint?
        let start: CFTimeInterval
        let duration: Double
        var popped = false
    }

    private var morph: Morph?
    private var droplets: [CALayer] = []
    static let overflowId = Int64.min + 7
    static let gather: Double = 0.2
    static let closeStagger: Double = 1.0 / 60
    static let dropletCount = 9
    private var overflow = 0
    private(set) var physics: AIDuckBubblePhysics?
    private var scale: CGFloat = 2
    static let avatarSide: CGFloat = 26

    init() {
        for layer in [back, front] {
            layer.masksToBounds = false
            layer.anchorPoint = .zero
        }
        film.type = .radial
        film.colors = [CGColor(red: 1, green: 1, blue: 1, alpha: 0.02), CGColor(red: 0.78, green: 0.88, blue: 1, alpha: 0.10), CGColor(red: 0.62, green: 0.80, blue: 1, alpha: 0.34)]
        film.locations = [0, 0.72, 1]
        film.startPoint = CGPoint(x: 0.5, y: 0.5)
        film.endPoint = CGPoint(x: 1, y: 1)
        film.mask = filmMask
        back.addSublayer(film)
        if #available(macOS 10.14, *) {
            sheen.type = .conic
        }
        sheen.startPoint = CGPoint(x: 0.5, y: 0.5)
        sheen.endPoint = CGPoint(x: 0.5, y: 0)
        sheen.colors = [
            CGColor(red: 1.0, green: 0.55, blue: 0.85, alpha: 0.55),
            CGColor(red: 0.55, green: 0.75, blue: 1.0, alpha: 0.5),
            CGColor(red: 0.45, green: 1.0, blue: 0.85, alpha: 0.45),
            CGColor(red: 1.0, green: 0.95, blue: 0.55, alpha: 0.5),
            CGColor(red: 1.0, green: 0.55, blue: 0.85, alpha: 0.55)
        ]
        sheenMask.fillColor = nil
        sheenMask.strokeColor = CGColor(gray: 1, alpha: 1)
        sheenMask.lineWidth = 3.5
        sheen.mask = sheenMask
        front.addSublayer(sheen)
        rim.fillColor = nil
        rim.strokeColor = CGColor(gray: 1, alpha: 0.62)
        rim.lineWidth = 1
        rim.shadowColor = CGColor(red: 0.35, green: 0.55, blue: 0.9, alpha: 1)
        rim.shadowOpacity = 0.35
        rim.shadowRadius = 3
        rim.shadowOffset = .zero
        front.addSublayer(rim)
        for layer in [glint, glintSmall] {
            layer.type = .radial
            layer.colors = [CGColor(gray: 1, alpha: 0.9), CGColor(gray: 1, alpha: 0)]
            layer.startPoint = CGPoint(x: 0.5, y: 0.5)
            layer.endPoint = CGPoint(x: 1, y: 1)
            front.addSublayer(layer)
        }
    }

    var membraneBounds: CGRect {
        return rim.path?.boundingBoxOfPath ?? .zero
    }

    var isMorphing: Bool {
        return morph != nil
    }

    var filmOpacity: Float {
        return film.opacity
    }

    var dropletOpacity: Float {
        return droplets.map(\.opacity).max() ?? 0
    }

    var members: [Int64] {
        return physics?.members ?? []
    }

    func configure(members: [Int64], duckCenter: CGPoint, duckRadius: CGFloat, bounds: CGRect, busy: Bool) {
        if var physics {
            physics.setMembers(members)
            physics.busy = busy
            physics.bounds = bounds
            physics.duckCenter = duckCenter
            self.physics = physics
        } else {
            physics = AIDuckBubblePhysics(duckCenter: duckCenter, duckRadius: duckRadius, members: members, bounds: bounds, busy: busy)
        }
        syncAvatars()
        render()
    }

    func setBusy(_ busy: Bool) {
        physics?.busy = busy
    }

    func hideCore() {
        physics?.hideCore()
    }

    func advancePhysics(_ elapsed: Double) {
        physics?.advance(elapsed)
        render()
    }

    func resting(_ id: Int64) -> (center: CGPoint, side: CGFloat, angle: CGFloat)? {
        guard let physics, let index = physics.avatars.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let avatar = physics.avatars[index]
        let point = physics.avatarScreenPositions[index]
        let bob = 1 + 0.025 * CGFloat(sin(physics.time * 0.9 + avatar.phase))
        let side = physics.layout.avatar * 2 * physics.scale * max(0, avatar.presence) * bob * (avatar.id == AIDuckChatBubbleRenderer.overflowId ? 0.8 : 1)
        return (point, side, avatar.angle)
    }

    func setContentsScale(_ scale: CGFloat) {
        self.scale = scale
        ([back, front, film, filmMask, sheen, sheenMask, rim, glint, glintSmall] + Array(avatars.values)).forEach { $0.contentsScale = scale }
    }

    func setImage(_ image: CGImage?, for id: Int64) {
        images[id] = image
        guard let layer = avatars[id], (layer.contents as AnyObject?) !== image else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = image
        CATransaction.commit()
    }

    func move(duckCenter: CGPoint, bounds: CGRect) {
        physics?.duckCenter = duckCenter
        physics?.bounds = bounds
    }

    func advance(_ elapsed: Double) {
        physics?.advance(elapsed)
        syncAvatars()
        render()
    }

    func contains(_ point: CGPoint) -> Bool {
        return physics?.contains(point) ?? false
    }

    var isCalm: Bool {
        return morph == nil && flights.isEmpty && droplets.isEmpty && (physics?.isCalm ?? false)
    }

    private(set) var avatarTransactions = 0

    private func avatarOrder(_ physics: AIDuckBubblePhysics) -> [Int64] {
        let members = physics.members
        return members + physics.avatars.lazy.filter { !members.contains($0.id) }.map(\.id)
    }

    private func avatarsInSync(_ physics: AIDuckBubblePhysics) -> Bool {
        guard avatars.count == physics.avatars.count, physics.avatars.allSatisfy({ avatars[$0.id] != nil }) else {
            return false
        }
        return avatarOrder(physics) == syncedOrder
    }

    private var syncedOrder: [Int64] = []

    private func syncAvatars() {
        guard let physics, !avatarsInSync(physics) else {
            return
        }
        avatarTransactions += 1
        let live = Set(physics.avatars.map(\.id))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }
        for (id, layer) in avatars where !live.contains(id) && flights[id] == nil {
            layer.removeFromSuperlayer()
            avatars[id] = nil
        }
        for avatar in physics.avatars where avatars[avatar.id] == nil {
            let layer = CALayer()
            let side = AIDuckChatBubbleRenderer.avatarSide
            layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            layer.cornerRadius = side / 2
            layer.masksToBounds = true
            layer.contents = images[avatar.id]
            layer.backgroundColor = CGColor(red: 0.62, green: 0.78, blue: 1, alpha: 0.35)
            layer.contentsGravity = .resizeAspectFill
            layer.borderWidth = 1
            layer.borderColor = CGColor(gray: 1, alpha: 0.55)
            layer.contentsScale = scale
            layer.minificationFilter = .trilinear
            front.insertSublayer(layer, below: sheen)
            avatars[avatar.id] = layer
        }
        let ordered = physics.members.compactMap { avatars[$0] } + physics.avatars.filter { !physics.members.contains($0.id) }.compactMap { avatars[$0.id] }
        let current = (front.sublayers ?? []).filter { layer in ordered.contains { $0 === layer } }
        if !zip(current, ordered).allSatisfy({ $0 === $1 }) || current.count != ordered.count {
            for layer in ordered {
                front.insertSublayer(layer, below: sheen)
            }
        }
        syncedOrder = avatarOrder(physics)
    }

    func avatarFrames() -> [Int64: CGRect] {
        guard let physics else {
            return [:]
        }
        let points = physics.avatarScreenPositions
        let side = physics.layout.avatar * 2 * physics.scale
        var result: [Int64: CGRect] = [:]
        for (avatar, point) in zip(physics.avatars, points) where !avatar.leaving {
            if flights[avatar.id] != nil, let layer = avatars[avatar.id] {
                let size = AIDuckChatBubbleRenderer.avatarSide * layer.affineTransform().a
                result[avatar.id] = CGRect(x: layer.position.x - size / 2, y: layer.position.y - size / 2, width: size, height: size)
            } else {
                result[avatar.id] = CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side)
            }
        }
        return result
    }

    func render() {
        guard let physics else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if morph == nil {
            applyMembrane(AIDuckChatBubbleRenderer.smoothPath(physics.nodes.map(\.position)), center: physics.projected, size: CGSize(width: physics.radius * 2, height: physics.radius * 2), opacity: physics.opacity, thinning: 0, avatars: physics.opacity)
        }
        let points = physics.avatarScreenPositions
        let base = AIDuckChatBubbleRenderer.avatarSide
        for (avatar, point) in zip(physics.avatars, points) {
            guard let layer = avatars[avatar.id], flights[avatar.id] == nil else {
                continue
            }
            let bob = 1 + 0.025 * CGFloat(sin(physics.time * 0.9 + avatar.phase))
            let size = physics.layout.avatar * 2 * physics.scale * max(0, avatar.presence) * bob * (avatar.id == AIDuckChatBubbleRenderer.overflowId ? 0.8 : 1)
            layer.position = point
            layer.opacity = Float(min(1, max(0, avatar.presence) * 1.4))
            layer.setAffineTransform(CGAffineTransform(rotationAngle: avatar.angle).scaledBy(x: size / base, y: size / base))
        }
        CATransaction.commit()
    }

    var core: (center: CGPoint, radius: CGFloat, level: CGFloat)? {
        guard let physics else {
            return nil
        }
        return (physics.projected, AIDuckBubblePhysics.Layout.coreRadius * physics.scale, physics.coreLevel)
    }

    func fly(_ id: Int64, from: CGRect, to target: @escaping () -> CGRect?, fallback: CGRect, duration: Double, delay: Double, holds: Bool, now: CFTimeInterval, completion: (() -> Void)?) {
        guard avatars[id] != nil else {
            completion?()
            return
        }
        let replaced = flights[id]?.completion
        flights[id] = Flight(from: from, target: target, last: target() ?? fallback, start: now + delay, duration: duration, holds: holds, steady: 0, landed: nil, completion: completion)
        replaced?()
        advanceFlights(now)
    }

    func clearFlights() {
        flights.removeAll()
        morph = nil
        droplets.forEach { $0.removeFromSuperlayer() }
        droplets.removeAll()
    }

    private func applyMembrane(_ path: CGPath, center: CGPoint, size: CGSize, opacity: CGFloat, thinning: CGFloat, avatars: CGFloat = 1) {
        let box = path.boundingBoxOfPath.insetBy(dx: -8, dy: -8)
        for layer in [film, sheen] {
            layer.frame = box
        }
        var local = CGAffineTransform(translationX: -box.minX, y: -box.minY)
        let shifted = path.copy(using: &local) ?? path
        filmMask.path = shifted
        sheenMask.path = shifted
        sheenMask.lineWidth = 3.5 * (1 - 0.7 * thinning)
        rim.lineWidth = 1 - 0.7 * thinning
        rim.path = path
        rim.shadowPath = path.copy(strokingWithWidth: max(0.3, rim.lineWidth), lineCap: .round, lineJoin: .round, miterLimit: 1)
        back.opacity = Float(opacity)
        front.opacity = Float(avatars)
        film.opacity = Float(opacity * (1 - 0.65 * thinning))
        sheen.opacity = Float(opacity * (1 - thinning))
        rim.opacity = Float(opacity * (1 - 0.5 * thinning))
        glint.opacity = Float(opacity * (1 - thinning))
        glintSmall.opacity = glint.opacity
        let rotation = CGFloat((physics?.time ?? 0) * 0.35)
        sheen.endPoint = CGPoint(x: 0.5 + 0.5 * cos(rotation), y: 0.5 + 0.5 * sin(rotation))
        let rx = size.width / 2, ry = size.height / 2
        glint.frame = CGRect(x: center.x - rx * 0.62, y: center.y + ry * 0.18, width: rx * 0.5, height: ry * 0.34)
        glintSmall.frame = CGRect(x: center.x + rx * 0.34, y: center.y - ry * 0.62, width: rx * 0.18, height: ry * 0.12)
    }

    static func capsulePoint(_ rect: CGRect, angle: Double) -> CGPoint {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let b = min(rect.width, rect.height) / 2
        let half = max(0, max(rect.width, rect.height) / 2 - b)
        let horizontal = rect.width >= rect.height
        let dx = CGFloat(cos(angle)), dy = CGFloat(sin(angle))
        func inside(_ t: CGFloat) -> Bool {
            let x = t * dx, y = t * dy
            let along = horizontal ? x : y
            let across = horizontal ? y : x
            let clamped = max(-half, min(half, along))
            return (along - clamped) * (along - clamped) + across * across <= b * b
        }
        var low: CGFloat = 0, high = half + b + 1
        for _ in 0 ..< 18 {
            let mid = (low + high) / 2
            if inside(mid) {
                low = mid
            } else {
                high = mid
            }
        }
        return CGPoint(x: center.x + low * dx, y: center.y + low * dy)
    }

    func morphMembrane(opening: Bool, capsule: @escaping () -> CGRect?, fallback: CGRect, duration: Double, now: CFTimeInterval) {
        guard physics != nil else {
            return
        }
        droplets.forEach { $0.removeFromSuperlayer() }
        droplets.removeAll()
        morph = Morph(opening: opening, capsule: capsule, lastCapsule: capsule() ?? fallback, start: now, duration: duration)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !opening {
            for i in 0 ..< AIDuckChatBubbleRenderer.dropletCount {
                let side: CGFloat = i % 3 == 0 ? 3 : 2
                let drop = CALayer()
                drop.bounds = CGRect(x: 0, y: 0, width: side, height: side)
                drop.cornerRadius = side / 2
                drop.backgroundColor = i % 2 == 0 ? CGColor(red: 0.78, green: 0.9, blue: 1, alpha: 0.9) : CGColor(red: 1, green: 0.8, blue: 0.95, alpha: 0.85)
                drop.contentsScale = scale
                drop.opacity = 0
                front.addSublayer(drop)
                droplets.append(drop)
            }
        }
        advanceMorph(now)
        CATransaction.commit()
    }

    private var flyingBox: CGRect? {
        let base = AIDuckChatBubbleRenderer.avatarSide
        let frames = flights.keys.compactMap { id -> CGRect? in
            guard let layer = avatars[id] else {
                return nil
            }
            let side = base * layer.affineTransform().a
            return CGRect(x: layer.position.x - side / 2, y: layer.position.y - side / 2, width: side, height: side)
        }
        guard let first = frames.first else {
            return nil
        }
        return frames.dropFirst().reduce(first) { $0.union($1) }
    }

    private func advanceMorph(_ now: CFTimeInterval) {
        guard var state = morph, let physics else {
            return
        }
        let header = state.capsule() ?? state.lastCapsule
        state.lastCapsule = header
        let t = max(0, min(1, (now - state.start) / max(0.001, state.duration)))
        let e = CGFloat(1 - pow(1 - t, 2.6))
        let carried = flyingBox ?? state.carried ?? header
        state.carried = carried
        let capsule = carried.insetBy(dx: -4, dy: -4)
        let bubbleCenter = physics.projected
        let capsuleCenter = CGPoint(x: capsule.midX, y: capsule.midY)
        var need: CGFloat = 0
        let base = AIDuckChatBubbleRenderer.avatarSide
        for id in flights.keys {
            guard let layer = avatars[id] else {
                continue
            }
            let dx = layer.position.x - bubbleCenter.x
            let dy = layer.position.y - bubbleCenter.y
            let reach = hypot(dx, dy) + base * layer.affineTransform().a / 2
            let wall = physics.radius * physics.shape(atan2(Double(dy), Double(dx))) * 0.985 + 0.5
            need = max(need, reach / max(1, wall))
        }
        let contain = max(0, min(1, (need - 1) * 3)) * (state.opening ? 1 : 1 - smooth(0.85, 1, CGFloat(t)))
        let toCapsule = max(contain, state.opening ? smooth(0, 0.3, e) : 1 - smooth(0.6, 1, e))
        let center = CGPoint(x: bubbleCenter.x + (capsuleCenter.x - bubbleCenter.x) * toCapsule, y: bubbleCenter.y + (capsuleCenter.y - bubbleCenter.y) * toCapsule)
        let previous = state.center ?? center
        state.center = center
        let velocity = CGVector(dx: center.x - previous.x, dy: center.y - previous.y)
        let speed = hypot(velocity.dx, velocity.dy)
        let heading = speed > 0.01 ? CGVector(dx: velocity.dx / speed, dy: velocity.dy / speed) : CGVector(dx: 1, dy: 0)
        let stretch = 0.16 * CGFloat(sin(Double.pi * Double(e))) * min(1, speed / 4)
        let count = 48
        var points: [CGPoint] = []
        points.reserveCapacity(count)
        for i in 0 ..< count {
            let angle = Double(i) / Double(count) * 2 * .pi
            let r = physics.radius * physics.shape(angle)
            let round = CGPoint(x: bubbleCenter.x + r * CGFloat(cos(angle)) - center.x, y: bubbleCenter.y + r * CGFloat(sin(angle)) - center.y)
            let edge = AIDuckChatBubbleRenderer.capsulePoint(capsule, angle: angle)
            let pill = CGPoint(x: edge.x - center.x, y: edge.y - center.y)
            var offset = CGPoint(x: round.x + (pill.x - round.x) * toCapsule, y: round.y + (pill.y - round.y) * toCapsule)
            let along = offset.x * heading.dx + offset.y * heading.dy
            let across = CGPoint(x: offset.x - along * heading.dx, y: offset.y - along * heading.dy)
            offset = CGPoint(x: along * (1 + stretch) * heading.dx + across.x * (1 - stretch * 0.5), y: along * (1 + stretch) * heading.dy + across.y * (1 - stretch * 0.5))
            points.append(CGPoint(x: center.x + offset.x, y: center.y + offset.y))
        }
        let path = AIDuckChatBubbleRenderer.smoothPath(points)
        let box = path.boundingBoxOfPath
        let elapsed = now - state.start
        let gathered = state.opening ? 1 : smooth(0, 1, CGFloat(elapsed / (AIDuckChatBubbleRenderer.gather * 1.4)))
        let thinning = state.opening ? smooth(0.7, 1, e) : 1 - smooth(0.55, 1, gathered)
        let forming = state.opening ? 1 : smooth(0.45, 0.95, gathered)
        if !state.opening, !droplets.isEmpty {
            if gathered >= 1 {
                droplets.forEach { $0.removeFromSuperlayer() }
                droplets.removeAll()
            } else {
                let pill = capsule
                let middle = CGPoint(x: pill.midX, y: pill.midY)
                for (i, drop) in droplets.enumerated() {
                    let angle = Double(i) / Double(AIDuckChatBubbleRenderer.dropletCount) * 2 * .pi + 0.3
                    let edge = AIDuckChatBubbleRenderer.capsulePoint(pill, angle: angle)
                    let dx = edge.x - middle.x, dy = edge.y - middle.y
                    let length = max(0.001, hypot(dx, dy))
                    let distance = (5 + CGFloat(i % 3) * 3) * (1 - gathered)
                    drop.position = CGPoint(x: edge.x + dx / length * distance, y: edge.y + dy / length * distance - 3 * (1 - gathered))
                    let shown = gathered < 0.6 ? gathered / 0.6 * 0.8 : 0.8 + (gathered - 0.6) / 0.4 * 0.2
                    drop.opacity = Float(shown * (1 - smooth(0.82, 1, gathered)))
                    let size = 0.4 + 0.8 * gathered
                    drop.setAffineTransform(CGAffineTransform(scaleX: size, y: size))
                }
            }
        }
        if !state.popped {
            applyMembrane(path, center: center, size: box.size, opacity: physics.opacity * forming, thinning: thinning, avatars: physics.opacity)
        }
        if t >= 1, !state.opening {
            morph = nil
            render()
            return
        }
        morph = state
    }

    private func smooth(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = max(0, min(1, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    func popMembrane() {
        guard var state = morph, !state.popped else {
            return
        }
        state.popped = true
        morph = state
        let capsule = (flyingBox ?? state.lastCapsule).insetBy(dx: -4, dy: -4)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in [film, sheen, rim, glint, glintSmall] {
            layer.opacity = 0
        }
        CATransaction.commit()
        let count = AIDuckChatBubbleRenderer.dropletCount
        for i in 0 ..< count {
            let angle = Double(i) / Double(count) * 2 * .pi + 0.3
            let start = AIDuckChatBubbleRenderer.capsulePoint(capsule, angle: angle)
            let center = CGPoint(x: capsule.midX, y: capsule.midY)
            let dx = start.x - center.x, dy = start.y - center.y
            let length = max(0.001, hypot(dx, dy))
            let distance: CGFloat = 5 + CGFloat(i % 3) * 3
            let end = CGPoint(x: start.x + dx / length * distance, y: start.y + dy / length * distance - 3)
            let side: CGFloat = i % 3 == 0 ? 3 : 2
            let drop = CALayer()
            drop.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            drop.cornerRadius = side / 2
            drop.backgroundColor = i % 2 == 0 ? CGColor(red: 0.78, green: 0.9, blue: 1, alpha: 0.9) : CGColor(red: 1, green: 0.8, blue: 0.95, alpha: 0.85)
            drop.contentsScale = scale
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            drop.position = end
            drop.opacity = 0
            front.addSublayer(drop)
            CATransaction.commit()
            let move = CABasicAnimation(keyPath: "position")
            move.fromValue = NSValue(point: start)
            move.toValue = NSValue(point: end)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [1, 0.8, 0]
            fade.keyTimes = [0, 0.4, 1]
            let shrink = CABasicAnimation(keyPath: "transform.scale")
            shrink.fromValue = 1.2
            shrink.toValue = 0.4
            let group = CAAnimationGroup()
            group.animations = [move, fade, shrink]
            group.duration = 0.3
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            drop.add(group, forKey: "duck.droplet")
            droplets.append(drop)
        }
    }

    func advanceFlights(_ now: CFTimeInterval) {
        defer {
            if morph != nil {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                advanceMorph(now)
                CATransaction.commit()
            }
        }
        guard !flights.isEmpty else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var finished: [() -> Void] = []
        let base = AIDuckChatBubbleRenderer.avatarSide
        for (id, var flight) in flights {
            guard let layer = avatars[id] else {
                flights[id] = nil
                continue
            }
            let rest = flight.holds ? nil : resting(id)
            let target = rest.map { CGRect(x: $0.center.x - $0.side / 2, y: $0.center.y - $0.side / 2, width: $0.side, height: $0.side) } ?? flight.target() ?? flight.last
            let moved = abs(target.midX - flight.last.midX) + abs(target.midY - flight.last.midY) + abs(target.width - flight.last.width)
            flight.steady = moved < 0.25 ? flight.steady + 1 : 0
            flight.last = target
            let t = max(0, min(1, (now - flight.start) / max(0.001, flight.duration)))
            let e = CGFloat(1 - pow(1 - t, 2.6))
            let a = CGPoint(x: flight.from.midX, y: flight.from.midY)
            let b = CGPoint(x: target.midX, y: target.midY)
            let low = a.y <= b.y ? a : b
            let high = a.y <= b.y ? b : a
            let control = CGPoint(x: (a.x + b.x) / 2 - (high.y - low.y) * 0.22, y: (a.y + b.y) / 2 + (high.x - low.x) * 0.22)
            let u = 1 - e
            let point = CGPoint(x: u * u * a.x + 2 * u * e * control.x + e * e * b.x, y: u * u * a.y + 2 * u * e * control.y + e * e * b.y)
            let side = flight.from.width + (target.width - flight.from.width) * e
            layer.position = point
            layer.opacity = 1
            layer.setAffineTransform(CGAffineTransform(rotationAngle: (rest?.angle ?? 0) * e).scaledBy(x: side / base, y: side / base))
            if t >= 1 {
                if flight.landed == nil {
                    flight.landed = now
                }
                if let completion = flight.completion, flight.steady >= 2 || now - (flight.landed ?? now) > 0.35 {
                    finished.append(completion)
                    flight.completion = nil
                }
            }
            if t >= 1, !flight.holds, flight.completion == nil {
                flights[id] = nil
            } else {
                flights[id] = flight
            }
        }
        CATransaction.commit()
        finished.forEach { $0() }
    }

    func setOverflow(_ count: Int) {
        guard count != overflow else {
            return
        }
        overflow = count
        guard count > 0 else {
            return
        }
        let side = 64
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return
        }
        context.setFillColor(presentation.contentFilter.apply(NSColor(srgbRed: 0.36, green: 0.52, blue: 0.78, alpha: 1)).cgColor)
        context.fillEllipse(in: CGRect(x: 0, y: 0, width: side, height: side))
        let text = "+\(count)" as CFString
        let font: CTFont? = NSFont.themed(count > 9 ? 26 : 30, weight: .bold)
        let attributed = CFAttributedStringCreateMutable(nil, 0)!
        CFAttributedStringReplaceString(attributed, CFRange(location: 0, length: 0), text)
        let range = CFRange(location: 0, length: CFStringGetLength(text))
        if let font {
            CFAttributedStringSetAttribute(attributed, range, kCTFontAttributeName, font)
        }
        CFAttributedStringSetAttribute(attributed, range, kCTForegroundColorAttributeName, CGColor(gray: 1, alpha: 1))
        let line = CTLineCreateWithAttributedString(attributed)
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        context.textPosition = CGPoint(x: (CGFloat(side) - bounds.width) / 2 - bounds.minX, y: (CGFloat(side) - bounds.height) / 2 - bounds.minY)
        CTLineDraw(line, context)
        setImage(context.makeImage(), for: AIDuckChatBubbleRenderer.overflowId)
    }

    static func smoothPath(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        let count = points.count
        guard count > 2 else {
            return path
        }
        path.move(to: points[0])
        for i in 0 ..< count {
            let p0 = points[(i - 1 + count) % count]
            let p1 = points[i]
            let p2 = points[(i + 1) % count]
            let p3 = points[(i + 2) % count]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        path.closeSubpath()
        return path
    }
}
