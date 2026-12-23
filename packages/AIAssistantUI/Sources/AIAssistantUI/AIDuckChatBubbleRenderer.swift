import Foundation
import LoomCore
import TelegramTheme; import Colors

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
    struct Pose {
        var center: CGPoint
        var side: CGFloat
        var angle: CGFloat = 0
        var opacity: CGFloat = 1

        var frame: CGRect { CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side) }
    }

    var onChange: ((Value) -> Void)?
    var isPaused = false {
        didSet { if isPaused != oldValue { publish() } }
    }
    private var poses: [Int64: Pose] = [:]
    private var order: [Int64] = []
    private var imageRevisions: [Int64: Int] = [:]
    private var membrane: Value = .null
    private var droplets: [Value] = []
    private var gathered: CGFloat = 1
    struct Flight {
        let from: CGRect
        let target: () -> CGRect?
        var last: CGRect
        let start: TimeInterval
        let duration: Double
        let holds: Bool
        var steady: Int
        var landed: TimeInterval?
        var completion: (() -> Void)?
    }

    private var flights: [Int64: Flight] = [:]

    struct Morph {
        let opening: Bool
        let capsule: () -> CGRect?
        var lastCapsule: CGRect
        var carried: CGRect?
        var center: CGPoint?
        let start: TimeInterval
        let duration: Double
        var popped = false
    }

    private var morph: Morph?
    static let overflowId = Int64.min + 7
    static let gather: Double = 0.2
    static let closeStagger: Double = 1.0 / 60
    static let dropletCount = 9
    private var overflow = 0
    private(set) var physics: AIDuckBubblePhysics?
    static let avatarSide: CGFloat = 26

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
        render()
        publish()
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

    private func flip(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: (physics?.bounds.maxY ?? 0) - point.y) }

    private func flip(_ rect: CGRect) -> CGRect { CGRect(x: rect.minX, y: (physics?.bounds.maxY ?? 0) - rect.maxY, width: rect.width, height: rect.height) }

    func resting(_ id: Int64) -> (center: CGPoint, side: CGFloat, angle: CGFloat)? {
        guard let physics, let index = physics.avatars.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let avatar = physics.avatars[index]
        let point = physics.avatarScreenPositions[index]
        let bob = 1 + 0.025 * CGFloat(sin(physics.time * 0.9 + avatar.phase))
        let side = physics.layout.avatar * 2 * physics.scale * max(0, avatar.presence) * bob * (avatar.id == Self.overflowId ? 0.8 : 1)
        return (point, side, avatar.angle)
    }

    func showImage(for id: Int64) {
        imageRevisions[id, default: 0] += 1
        publish()
    }

    static func imageOwner(_ name: String) -> Int64? {
        let parts = name.split(separator: ":")
        return parts.count == 3 && parts[0] == "duck.avatar" ? Int64(parts[1]) : nil
    }

    func move(duckCenter: CGPoint, bounds: CGRect) {
        physics?.duckCenter = duckCenter
        physics?.bounds = bounds
    }

    func advance(_ elapsed: Double) {
        physics?.advance(elapsed)
        render()
        publish()
    }

    func contains(_ point: CGPoint) -> Bool {
        return physics?.contains(flip(point)) ?? false
    }

    var isCalm: Bool {
        return morph == nil && flights.isEmpty && droplets.isEmpty && (physics?.isCalm ?? false)
    }

    func avatarFrames() -> [Int64: CGRect] {
        guard let physics else {
            return [:]
        }
        let side = physics.layout.avatar * 2 * physics.scale
        return zip(physics.avatars, physics.avatarScreenPositions).reduce(into: [:]) { frames, item in
            guard !item.0.leaving else { return }
            let flying = flights[item.0.id] == nil ? nil : poses[item.0.id]
            frames[item.0.id] = flip((flying ?? Pose(center: item.1, side: side)).frame)
        }
    }

    private func render() {
        guard let physics else {
            return
        }
        if morph == nil {
            let side = physics.radius * 2
            membrane = shape(physics.nodes.map(\.position), center: physics.projected, size: CGSize(width: side, height: side), forming: 1, thinning: 0)
        }
        order = physics.avatars.map(\.id)
        poses = poses.filter { flights[$0.key] != nil }
        for avatar in physics.avatars where flights[avatar.id] == nil {
            guard let rest = resting(avatar.id) else { continue }
            poses[avatar.id] = Pose(center: rest.center, side: rest.side, angle: rest.angle, opacity: min(1, max(0, avatar.presence) * 1.4))
        }
    }

    private func publish() {
        guard let physics, let onChange else { return }
        let avatars: [Value] = (poses.keys.filter { !order.contains($0) }.sorted() + order).compactMap { id in
            guard let pose = poses[id] else { return nil }
            let center = flip(pose.center)
            return ["id": .string(String(id)), "image": .string(imageRevisions[id].map { "duck.avatar:\(id):\($0)" } ?? ""), "more": .int(id == Self.overflowId ? overflow : 0),
                    "x": number(center.x), "y": number(center.y), "k": number(pose.side / Self.avatarSide), "turn": number(-pose.angle * 180 / .pi), "o": number(pose.opacity)]
        }
        let center = flip(physics.projected)
        let core: Value = isPaused || physics.coreLevel <= 0.02 ? .null : ["x": number(center.x), "y": number(center.y), "o": number(min(1, physics.coreLevel * 1.2))]
        onChange(["membrane": membrane, "o": number(physics.opacity), "avatars": .list(avatars), "core": core,
                  "drops": .list(droplets), "gathered": number(gathered), "popped": .bool(morph?.popped == true)])
    }

    private func number(_ value: CGFloat) -> Value { .double(Double(value)) }

    func fly(_ id: Int64, from: CGRect, to target: @escaping () -> CGRect?, fallback: CGRect, duration: Double, delay: Double, holds: Bool, now: TimeInterval, completion: (() -> Void)?) {
        guard poses[id] != nil else {
            completion?()
            return
        }
        let replaced = flights[id]?.completion
        let landing = { [weak self] in target().map { rect in self?.flip(rect) ?? rect } }
        flights[id] = Flight(from: flip(from), target: landing, last: landing() ?? flip(fallback), start: now + delay, duration: duration, holds: holds, steady: 0, landed: nil, completion: completion)
        replaced?()
        advanceFlights(now)
    }

    func clearFlights() {
        flights.removeAll()
        morph = nil
        droplets = []
        publish()
    }

    private func shape(_ points: [CGPoint], center: CGPoint, size: CGSize?, forming: CGFloat, thinning: CGFloat) -> Value {
        let count = points.count
        guard count > 2, let physics else { return .null }
        let curves = points.indices.map { index -> (CGPoint, CGPoint, CGPoint) in
            let before = points[(index + count - 1) % count], from = points[index], to = points[(index + 1) % count], after = points[(index + 2) % count]
            let first = CGPoint(x: from.x + (to.x - before.x) / 6, y: from.y + (to.y - before.y) / 6)
            let second = CGPoint(x: to.x - (after.x - from.x) / 6, y: to.y - (after.y - from.y) / 6)
            return (first, second, to)
        }
        let middles = zip(points, curves).map { from, curve -> CGPoint in
            let x = from.x + 3 * (curve.0.x + curve.1.x) + curve.2.x, y = from.y + 3 * (curve.0.y + curve.1.y) + curve.2.y
            return CGPoint(x: x / 8, y: y / 8)
        }
        let box = (points + middles).reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        let frame = box.insetBy(dx: -8, dy: -8), corner = flip(frame).origin, middle = flip(center)
        func text(_ point: CGPoint) -> String {
            let x = ((point.x - frame.minX) * 100).rounded() / 100, y = ((frame.maxY - point.y) * 100).rounded() / 100
            return "\(Double(x)) \(Double(y))"
        }
        let steps = curves.map { "C\(text($0.0)) \(text($0.1)) \(text($0.2))" }
        let path = "M\(text(points[0]))\(steps.joined())Z"
        let size = size ?? box.size
        return ["d": .string(path), "x": number(corner.x), "y": number(corner.y), "w": number(frame.width), "h": number(frame.height),
                "cx": number(middle.x), "cy": number(middle.y), "rx": number(size.width / 2), "ry": number(size.height / 2),
                "o": number(physics.opacity * forming), "thin": number(thinning), "turn": .double(physics.time * 0.35)]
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

    func morphMembrane(opening: Bool, capsule: @escaping () -> CGRect?, fallback: CGRect, duration: Double, now: TimeInterval) {
        guard physics != nil else {
            return
        }
        droplets = []
        let landing = { [weak self] in capsule().map { rect in self?.flip(rect) ?? rect } }
        morph = Morph(opening: opening, capsule: landing, lastCapsule: landing() ?? flip(fallback), start: now, duration: duration)
        gathered = opening ? 1 : 0
        advanceMorph(now)
        publish()
    }

    private func dropletPath(_ index: Int, capsule: CGRect, spread: CGFloat) -> (start: CGPoint, end: CGPoint) {
        let angle = Double(index) / Double(Self.dropletCount) * 2 * .pi + 0.3
        let start = Self.capsulePoint(capsule, angle: angle)
        let dx = start.x - capsule.midX, dy = start.y - capsule.midY
        let length = max(0.001, hypot(dx, dy))
        let distance = (5 + CGFloat(index % 3) * 3) * spread
        return (start, CGPoint(x: start.x + dx / length * distance, y: start.y + dy / length * distance - 3 * spread))
    }

    private var flyingBox: CGRect? {
        let frames = flights.keys.compactMap { poses[$0]?.frame }
        return frames.first.map { frames.dropFirst().reduce($0) { $0.union($1) } }
    }

    private func dropletPaths(_ capsule: CGRect, spread: CGFloat) -> [Value] {
        (0 ..< Self.dropletCount).map { index in
            let path = dropletPath(index, capsule: capsule, spread: spread), start = flip(path.start), end = flip(path.end)
            return [number(start.x), number(start.y), number(end.x), number(end.y)]
        }
    }

    private func advanceMorph(_ now: TimeInterval) {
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
            guard let pose = poses[id] else {
                continue
            }
            let dx = pose.center.x - bubbleCenter.x
            let dy = pose.center.y - bubbleCenter.y
            let reach = hypot(dx, dy) + pose.side / 2
            let wall = physics.radius * physics.shape(atan2(Double(dy), Double(dx))) * 0.985 + 0.5
            need = max(need, reach / max(1, wall))
        }
        let contain = max(0, min(1, (need - 1) * 3)) * (state.opening ? 1 : 1 - smooth(0.85, 1, CGFloat(t)))
        let toCapsule = max(contain, state.opening ? smooth(0, 0.3, e) : 1 - smooth(0.6, 1, e))
        let center = CGPoint(x: bubbleCenter.x + (capsuleCenter.x - bubbleCenter.x) * toCapsule, y: bubbleCenter.y + (capsuleCenter.y - bubbleCenter.y) * toCapsule)
        let previous = state.center ?? center
        state.center = center
        let velocity = AIFloatingPhysics.Vector(dx: center.x - previous.x, dy: center.y - previous.y)
        let speed = hypot(velocity.dx, velocity.dy)
        let heading = speed > 0.01 ? AIFloatingPhysics.Vector(dx: velocity.dx / speed, dy: velocity.dy / speed) : AIFloatingPhysics.Vector(dx: 1, dy: 0)
        let stretch = 0.16 * CGFloat(sin(Double.pi * Double(e))) * min(1, speed / 4)
        let count = 48
        var points: [CGPoint] = []
        points.reserveCapacity(count)
        for i in 0 ..< count {
            let angle = Double(i) / Double(count) * 2 * .pi
            let r = physics.radius * physics.shape(angle)
            let round = CGPoint(x: bubbleCenter.x + r * CGFloat(cos(angle)) - center.x, y: bubbleCenter.y + r * CGFloat(sin(angle)) - center.y)
            let edge = Self.capsulePoint(capsule, angle: angle)
            let pill = CGPoint(x: edge.x - center.x, y: edge.y - center.y)
            var offset = CGPoint(x: round.x + (pill.x - round.x) * toCapsule, y: round.y + (pill.y - round.y) * toCapsule)
            let along = offset.x * heading.dx + offset.y * heading.dy
            let across = CGPoint(x: offset.x - along * heading.dx, y: offset.y - along * heading.dy)
            offset = CGPoint(x: along * (1 + stretch) * heading.dx + across.x * (1 - stretch * 0.5), y: along * (1 + stretch) * heading.dy + across.y * (1 - stretch * 0.5))
            points.append(CGPoint(x: center.x + offset.x, y: center.y + offset.y))
        }
        let elapsed = now - state.start
        gathered = state.opening ? 1 : smooth(0, 1, CGFloat(elapsed / (Self.gather * 1.4)))
        let thinning = state.opening ? smooth(0.7, 1, e) : 1 - smooth(0.55, 1, gathered)
        let forming = state.opening ? 1 : smooth(0.45, 0.95, gathered)
        droplets = state.popped ? droplets : state.opening || gathered >= 1 ? [] : dropletPaths(capsule, spread: 1 - gathered)
        membrane = state.popped ? .null : shape(points, center: center, size: nil, forming: forming, thinning: thinning)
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
        membrane = .null
        droplets = dropletPaths((flyingBox ?? state.lastCapsule).insetBy(dx: -4, dy: -4), spread: 1)
        publish()
    }

    func advanceFlights(_ now: TimeInterval) {
        defer {
            advanceMorph(now)
            publish()
        }
        guard !flights.isEmpty else {
            return
        }
        var finished: [() -> Void] = []
        for (id, var flight) in flights {
            guard poses[id] != nil else {
                flights[id] = nil
                continue
            }
            let rest = flight.holds ? nil : resting(id)
            let target = rest.map { Pose(center: $0.center, side: $0.side).frame } ?? flight.target() ?? flight.last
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
            poses[id] = Pose(center: point, side: side, angle: (rest?.angle ?? 0) * e)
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

    func setOverflow(_ count: Int) { overflow = count }
}
