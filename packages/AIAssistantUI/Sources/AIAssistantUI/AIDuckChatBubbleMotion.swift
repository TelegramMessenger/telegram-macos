import Foundation
import CoreGraphics
import LoomTelegram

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

struct AIDuckChatBubbleFrame: LoomEncodableRecord {
    struct Member: Encodable {
        let id, image: String
        let x, y, scale, angle, opacity: Double
        let more: Int
    }

    struct Drops: Encodable {
        let edge: [[Double]]
        let x, y, gathered: Double
        let burst: Bool
    }

    let nodes: [Double]
    let x, y, radius, opacity, thinning, turn, light: Double
    let core: [Double]
    let members: [Member]
    let drops: Drops?
}

final class AIDuckChatBubbleMotion {
    private struct Sprite {
        var center: CGPoint
        var side: CGFloat
        var angle: CGFloat
        var opacity: CGFloat
    }

    private struct Membrane {
        var points: [CGPoint] = []
        var center = CGPoint.zero
        var radius: CGFloat = 0
        var opacity: CGFloat = 0
        var thinning: CGFloat = 0
        var light: CGFloat = 0
    }

    private struct Drops {
        let capsule: CGRect
        let gathered: CGFloat
        let burst: Bool
    }

    private struct Flight {
        let from: CGRect
        let target: () -> CGRect?
        var last: CGRect
        let start: CFTimeInterval
        let duration: Double
        let holds: Bool
        var steady = 0
        var landed: CFTimeInterval?
        var completion: (() -> Void)?
    }

    private struct Morph {
        let opening: Bool
        let capsule: () -> CGRect?
        var lastCapsule: CGRect
        var carried: CGRect?
        var center: CGPoint?
        let start: CFTimeInterval
        let duration: Double
        var popped = false
    }

    static let overflowId = Int64.min + 7
    static let gather: Double = 0.2
    static let closeStagger: Double = 1.0 / 60
    static let dropletCount = 9
    static let avatarSide: CGFloat = 26

    private var sprites: [Int64: Sprite] = [:]
    private var order: [Int64] = []
    private var flights: [Int64: Flight] = [:]
    private var morph: Morph?
    private var membrane = Membrane()
    private var drops: Drops?
    private(set) var overflow = 0
    private(set) var physics: AIDuckBubblePhysics?

    var members: [Int64] {
        return physics?.members ?? []
    }

    var isCalm: Bool {
        return morph == nil && flights.isEmpty && drops == nil && (physics?.isCalm ?? false)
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
        settle()
    }

    func setBusy(_ busy: Bool) {
        physics?.busy = busy
    }

    func setOverflow(_ count: Int) {
        if count > 0 { overflow = count }
    }

    func hideCore() {
        physics?.hideCore()
    }

    func move(duckCenter: CGPoint, bounds: CGRect) {
        physics?.duckCenter = duckCenter
        physics?.bounds = bounds
    }

    func advance(_ elapsed: Double) {
        physics?.advance(elapsed)
        settle()
    }

    func contains(_ point: CGPoint) -> Bool {
        return physics?.contains(point) ?? false
    }

    private func settle() {
        guard let physics else { return }
        let live = physics.avatars.map(\.id)
        order = order.filter { !live.contains($0) && flights[$0] != nil } + live
        sprites = sprites.filter { order.contains($0.key) }
        if morph == nil {
            membrane = Membrane(points: physics.nodes.map(\.position), center: physics.projected, radius: physics.radius, opacity: physics.opacity, thinning: 0, light: physics.opacity)
        }
        for (avatar, point) in zip(physics.avatars, physics.avatarScreenPositions) where flights[avatar.id] == nil {
            sprites[avatar.id] = Sprite(center: point, side: side(avatar, physics), angle: avatar.angle, opacity: min(1, max(0, avatar.presence) * 1.4))
        }
    }

    private func side(_ avatar: AIDuckBubblePhysics.Avatar, _ physics: AIDuckBubblePhysics) -> CGFloat {
        let bob = 1 + 0.025 * CGFloat(sin(physics.time * 0.9 + avatar.phase))
        return physics.layout.avatar * 2 * physics.scale * max(0, avatar.presence) * bob * (avatar.id == AIDuckChatBubbleMotion.overflowId ? 0.8 : 1)
    }

    private static func square(_ center: CGPoint, _ side: CGFloat) -> CGRect {
        return CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    }

    func avatarFrames() -> [Int64: CGRect] {
        guard let physics else { return [:] }
        let side = physics.layout.avatar * 2 * physics.scale
        var result: [Int64: CGRect] = [:]
        for (avatar, point) in zip(physics.avatars, physics.avatarScreenPositions) where !avatar.leaving {
            let flying = flights[avatar.id] == nil ? nil : sprites[avatar.id]
            result[avatar.id] = AIDuckChatBubbleMotion.square(flying?.center ?? point, flying?.side ?? side)
        }
        return result
    }

    func fly(_ id: Int64, from: CGRect, to target: @escaping () -> CGRect?, fallback: CGRect, duration: Double, delay: Double, holds: Bool, now: CFTimeInterval, completion: (() -> Void)?) {
        guard sprites[id] != nil else {
            completion?()
            return
        }
        let replaced = flights[id]?.completion
        flights[id] = Flight(from: from, target: target, last: target() ?? fallback, start: now + delay, duration: duration, holds: holds, completion: completion)
        replaced?()
        advanceFlights(now)
    }

    func clearFlights() {
        flights.removeAll()
        morph = nil
        drops = nil
    }

    private func resting(_ id: Int64) -> (center: CGPoint, side: CGFloat, angle: CGFloat)? {
        guard let physics, let index = physics.avatars.firstIndex(where: { $0.id == id }) else { return nil }
        return (physics.avatarScreenPositions[index], side(physics.avatars[index], physics), physics.avatars[index].angle)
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
        guard physics != nil else { return }
        drops = nil
        morph = Morph(opening: opening, capsule: capsule, lastCapsule: capsule() ?? fallback, start: now, duration: duration)
        advanceMorph(now)
    }

    private var flyingBox: CGRect? {
        let frames = flights.keys.compactMap { sprites[$0] }.map { AIDuckChatBubbleMotion.square($0.center, $0.side) }
        return frames.first.map { frames.dropFirst().reduce($0) { $0.union($1) } }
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
        for id in flights.keys {
            guard let sprite = sprites[id] else {
                continue
            }
            let dx = sprite.center.x - bubbleCenter.x
            let dy = sprite.center.y - bubbleCenter.y
            let reach = hypot(dx, dy) + sprite.side / 2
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
            let edge = AIDuckChatBubbleMotion.capsulePoint(capsule, angle: angle)
            let pill = CGPoint(x: edge.x - center.x, y: edge.y - center.y)
            var offset = CGPoint(x: round.x + (pill.x - round.x) * toCapsule, y: round.y + (pill.y - round.y) * toCapsule)
            let along = offset.x * heading.dx + offset.y * heading.dy
            let across = CGPoint(x: offset.x - along * heading.dx, y: offset.y - along * heading.dy)
            offset = CGPoint(x: along * (1 + stretch) * heading.dx + across.x * (1 - stretch * 0.5), y: along * (1 + stretch) * heading.dy + across.y * (1 - stretch * 0.5))
            points.append(CGPoint(x: center.x + offset.x, y: center.y + offset.y))
        }
        let elapsed = now - state.start
        let gathered = state.opening ? 1 : smooth(0, 1, CGFloat(elapsed / (AIDuckChatBubbleMotion.gather * 1.4)))
        let thinning = state.opening ? smooth(0.7, 1, e) : 1 - smooth(0.55, 1, gathered)
        let forming = state.opening ? 1 : smooth(0.45, 0.95, gathered)
        if !state.opening {
            drops = gathered >= 1 ? nil : Drops(capsule: capsule, gathered: gathered, burst: false)
        }
        if !state.popped {
            membrane = Membrane(points: points, center: center, radius: 0, opacity: physics.opacity * forming, thinning: thinning, light: physics.opacity)
        }
        if t >= 1, !state.opening {
            morph = nil
            settle()
            return
        }
        morph = state
    }

    private func smooth(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = max(0, min(1, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    func popMembrane() {
        guard var state = morph, !state.popped else { return }
        state.popped = true
        morph = state
        membrane.opacity = 0
        drops = Drops(capsule: (flyingBox ?? state.lastCapsule).insetBy(dx: -4, dy: -4), gathered: 0, burst: true)
    }

    func advanceFlights(_ now: CFTimeInterval) {
        defer {
            advanceMorph(now)
        }
        guard !flights.isEmpty else {
            return
        }
        var finished: [() -> Void] = []
        for (id, var flight) in flights {
            guard sprites[id] != nil else {
                flights[id] = nil
                continue
            }
            let rest = flight.holds ? nil : resting(id)
            let target = rest.map { AIDuckChatBubbleMotion.square($0.center, $0.side) } ?? flight.target() ?? flight.last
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
            sprites[id] = Sprite(center: point, side: side, angle: (rest?.angle ?? 0) * e, opacity: 1)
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
        finished.forEach { $0() }
    }

    func frame(height: CGFloat, paused: Bool = false, image: (Int64) -> String) -> AIDuckChatBubbleFrame? {
        guard let physics else { return nil }
        func down(_ y: CGFloat) -> Double { Double(height - y) }
        let center = physics.projected
        let edge = drops.map { drops in
            (0 ..< AIDuckChatBubbleMotion.dropletCount).map { index in
                AIDuckChatBubbleMotion.capsulePoint(drops.capsule, angle: Double(index) / Double(AIDuckChatBubbleMotion.dropletCount) * 2 * .pi + 0.3)
            }
        }
        return AIDuckChatBubbleFrame(
            nodes: membrane.points.flatMap { [Double($0.x), down($0.y)] },
            x: Double(membrane.center.x), y: down(membrane.center.y), radius: Double(membrane.radius),
            opacity: Double(membrane.opacity), thinning: Double(membrane.thinning), turn: physics.time * 0.35, light: Double(membrane.light),
            core: [Double(center.x), down(center.y), paused ? 0 : Double(physics.coreLevel)],
            members: order.compactMap { id in
                sprites[id].map { sprite in
                    AIDuckChatBubbleFrame.Member(id: String(id), image: image(id), x: Double(sprite.center.x), y: down(sprite.center.y), scale: Double(sprite.side / AIDuckChatBubbleMotion.avatarSide), angle: -Double(sprite.angle), opacity: Double(sprite.opacity), more: id == AIDuckChatBubbleMotion.overflowId ? overflow : 0)
                }
            },
            drops: drops.map { AIDuckChatBubbleFrame.Drops(edge: (edge ?? []).map { [Double($0.x), down($0.y)] }, x: Double($0.capsule.midX), y: down($0.capsule.midY), gathered: Double($0.gathered), burst: $0.burst) })
    }
}
