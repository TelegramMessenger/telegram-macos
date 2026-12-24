import Foundation

package struct AIDuckBubblePhysics {
    package struct Vector {
        package var dx: CGFloat
        package var dy: CGFloat
        package static let zero = Vector(dx: 0, dy: 0)
        package var length: CGFloat { (dx * dx + dy * dy).squareRoot() }
    }

    package struct Avatar {
        package let id: Int64
        package var position: CGPoint
        package var velocity: Vector
        package var angle: CGFloat
        var spin: CGFloat
        package var presence: CGFloat
        var growth: CGFloat
        package var leaving: Bool
        package let phase: Double
    }

    package struct Node {
        package var position: CGPoint
    }

    struct Mode {
        var a: CGFloat = 0
        var b: CGFloat = 0
        var va: CGFloat = 0
        var vb: CGFloat = 0
    }

    package struct Layout: Equatable {
        package let bubble: CGFloat
        package let avatar: CGFloat
        package let core: CGFloat

        static let idleRadius: CGFloat = 14.5
        static let busyRadius: CGFloat = 17.5
        static let coreRadius: CGFloat = 4.5
        package static let wall: CGFloat = 0.94

        package static func make(count: Int, core: Bool) -> Layout {
            let n = max(1, count)
            let packing: [CGFloat] = [1.55, 2.2, 2.36, 2.62, 2.9, 3.15]
            let k = n <= packing.count ? packing[n - 1] : 3.2 + 0.25 * CGFloat(n - packing.count)
            let idle = min(9.4, idleRadius / k)
            guard core else {
                return Layout(bubble: idleRadius, avatar: idle, core: 0)
            }
            let annulus = (busyRadius * wall - coreRadius - 1) / 2
            let ring = coreRadius + annulus + 1
            let fit = CGFloat.pi * ring / CGFloat(n) * 0.9
            return Layout(bubble: busyRadius, avatar: min(idle, annulus, fit), core: coreRadius)
        }
    }

    static let substep: Double = 1.0 / 240.0
    static let maxSubsteps = 96
    static let nodeCount = 40
    static let modeOrders: [Int] = [2, 3, 4]
    static let modeFrequencies: [CGFloat] = [9, 15, 22]
    static let maxDeformation: CGFloat = 0.42
    static let tilt: CGFloat = 0.2
    static let leash: CGFloat = 70
    static let teleport: CGFloat = 160

    package var duckCenter: CGPoint
    package var duckRadius: CGFloat
    package var bounds: CGRect
    package var busy = false
    var orbitSpeed: Double = 2 * .pi / 14
    package private(set) var time: Double = 0
    private(set) var orbit: Double
    package private(set) var position: (x: CGFloat, y: CGFloat, z: CGFloat)
    package private(set) var velocity: (x: CGFloat, y: CGFloat, z: CGFloat) = (0, 0, 0)
    package private(set) var nodes: [Node]
    private(set) var modes: [Mode] = Array(repeating: Mode(), count: 3)
    private(set) var dent: CGFloat = 0
    private var dentVelocity: CGFloat = 0
    private var dentAngle: Double = 0
    package private(set) var avatars: [Avatar]
    package private(set) var coreLevel: CGFloat = 0
    package private(set) var layout: Layout
    package private(set) var front = true
    private(set) var maxStep: Int = 0
    private var accumulator: Double = 0
    private var lastDuck: CGPoint?
    private var duckVelocity = Vector.zero
    private var centerVelocity = Vector.zero
    private var centerAcceleration = Vector.zero

    package init(duckCenter: CGPoint, duckRadius: CGFloat, members: [Int64], bounds: CGRect, busy: Bool = false) {
        self.duckCenter = duckCenter
        self.duckRadius = duckRadius
        self.bounds = bounds
        self.busy = busy
        self.coreLevel = busy ? 1 : 0
        self.layout = Layout.make(count: members.count, core: busy)
        let roomLeft = duckCenter.x - NSMinX(bounds)
        let roomRight = NSMaxX(bounds) - duckCenter.x
        let needed = duckRadius + layout.bubble * 2.4 + 10
        self.orbit = roomLeft >= needed || roomLeft >= roomRight ? .pi : 0
        self.position = (0, 0, 0)
        self.nodes = []
        self.avatars = []
        let target = self.target(at: orbit)
        position = target
        let center = projected
        let radius = layout.bubble * scale
        nodes = (0 ..< AIDuckBubblePhysics.nodeCount).map { index in
            let angle = AIDuckBubblePhysics.slot(index)
            return Node(position: CGPoint(x: center.x + radius * CGFloat(cos(angle)), y: center.y + radius * CGFloat(sin(angle))))
        }
        avatars = members.map { id in
            Avatar(id: id, position: NSZeroPoint, velocity: .zero, angle: 0, spin: 0, presence: 1, growth: 0, leaving: false, phase: AIDuckBubblePhysics.phase(id))
        }
        for index in avatars.indices {
            avatars[index].position = home(index)
        }
    }

    package static func phase(_ id: Int64) -> Double {
        var x = UInt64(bitPattern: id) &* 0x9E3779B97F4A7C15
        x ^= x >> 29
        return Double(x % 10_000) / 10_000 * 2 * .pi
    }

    package var count: Int {
        return max(1, avatars.reduce(0) { $0 + ($1.leaving ? 0 : 1) })
    }

    package var members: [Int64] {
        return avatars.filter { !$0.leaving }.map(\.id)
    }

    package mutating func setMembers(_ ids: [Int64]) {
        let wanted = Set(ids)
        for index in avatars.indices {
            avatars[index].leaving = !wanted.contains(avatars[index].id)
        }
        var ordered: [Avatar] = []
        for id in ids {
            if let avatar = avatars.first(where: { $0.id == id }) {
                ordered.append(avatar)
            } else {
                let angle = AIDuckBubblePhysics.phase(id)
                ordered.append(Avatar(id: id, position: CGPoint(x: CGFloat(cos(angle)) * 1.5, y: CGFloat(sin(angle)) * 1.5), velocity: Vector(dx: CGFloat(cos(angle)) * 30, dy: CGFloat(sin(angle)) * 30), angle: 0, spin: 0, presence: 0, growth: 0, leaving: false, phase: angle))
            }
        }
        ordered.append(contentsOf: avatars.filter { $0.leaving })
        avatars = ordered
    }

    package static func slot(_ index: Int) -> Double {
        return Double(index) / Double(nodeCount) * 2 * .pi
    }

    var amplitude: CGFloat {
        return duckRadius + layout.bubble + 6
    }

    package var depth: CGFloat {
        return max(-1, min(1, position.z / max(1, amplitude)))
    }

    package var scale: CGFloat {
        return 1 - 0.13 * depth
    }

    package var opacity: CGFloat {
        return 1 - 0.3 * max(0, depth)
    }

    package var projected: CGPoint {
        return CGPoint(x: position.x, y: position.y + AIDuckBubblePhysics.tilt * position.z)
    }

    package var radius: CGFloat {
        return layout.bubble * scale
    }

    package func target(at angle: Double) -> (x: CGFloat, y: CGFloat, z: CGFloat) {
        let a = amplitude
        let r = layout.bubble * 1.35 + 4
        let left = max(0, min(a, duckCenter.x - (NSMinX(bounds) + r + 4)))
        let right = max(0, min(a, NSMaxX(bounds) - r - 4 - duckCenter.x))
        let c = CGFloat(cos(angle))
        let x = duckCenter.x + (c >= 0 ? right : left) * c
        let z = a * CGFloat(sin(angle))
        let low = NSMinY(bounds) + r + 4 + AIDuckBubblePhysics.tilt * a
        let high = NSMaxY(bounds) - r - 4 - AIDuckBubblePhysics.tilt * a
        let y = high > low ? max(low, min(high, duckCenter.y)) : NSMidY(bounds)
        return (x, y, z)
    }

    func home(_ index: Int) -> CGPoint {
        let layout = self.layout
        let count = self.count
        let index = avatars[..<min(index, avatars.count)].reduce(0) { $0 + ($1.leaving ? 0 : 1) }
        let level = min(1, layout.core / Layout.coreRadius)
        let inner = (layout.core + layout.avatar + 1) * level
        let spread = count > 1 ? layout.avatar / CGFloat(sin(Double.pi / Double(count))) + 0.4 : 0
        let outer = layout.bubble * Layout.wall - layout.avatar
        let ring = count == 1 ? inner : min(max(inner, spread), max(inner, outer))
        guard ring > 0.01 else {
            return NSZeroPoint
        }
        let turn = time * (0.18 + 0.5 * Double(coreLevel))
        let angle = Double(index) / Double(count) * 2 * .pi + turn + 0.6
        return CGPoint(x: ring * CGFloat(cos(angle)), y: ring * CGFloat(sin(angle)))
    }

    package var avatarScreenPositions: [CGPoint] {
        let center = projected
        let s = scale
        return avatars.map { CGPoint(x: center.x + $0.position.x * s, y: center.y + $0.position.y * s) }
    }

    package func shape(_ angle: Double) -> CGFloat {
        var factor: CGFloat = 1
        for (index, order) in AIDuckBubblePhysics.modeOrders.enumerated() {
            let k = Double(order) * angle
            factor += modes[index].a * CGFloat(cos(k)) + modes[index].b * CGFloat(sin(k))
        }
        if dent > 0.0001 {
            var delta = angle - dentAngle
            while delta > .pi { delta -= 2 * .pi }
            while delta < -.pi { delta += 2 * .pi }
            factor -= dent * CGFloat(exp(-(delta * delta) / (2 * 0.5 * 0.5)))
        }
        return max(0.5, factor)
    }

    package func contains(_ point: CGPoint) -> Bool {
        let center = projected
        let dx = point.x - center.x
        let dy = point.y - center.y
        let distance = (dx * dx + dy * dy).squareRoot()
        return distance <= radius * shape(atan2(Double(dy), Double(dx)))
    }

    package mutating func hideCore() {
        coreLevel = 0
    }

    struct Calm {
        static let core: CGFloat = 0.01
        static let duckSpeed: CGFloat = 0.5
        static let dentSpeed: CGFloat = 0.6
        static let drift: CGFloat = 6
        static let acceleration: CGFloat = 60
        static let modeSpeed: CGFloat = 0.08
        static let presence: CGFloat = 0.01
        static let growth: CGFloat = 0.05
        static let avatarSpeed: CGFloat = 40
        static let layout: CGFloat = 0.01
    }

    var drift: CGFloat {
        let goal = target(at: orbit)
        let dx = position.x - goal.x, dy = position.y - goal.y, dz = position.z - goal.z
        return (dx * dx + dy * dy + dz * dz).squareRoot()
    }

    package var isCalm: Bool {
        guard !busy, coreLevel < Calm.core, abs(dentVelocity) < Calm.dentSpeed else {
            return false
        }
        guard duckVelocity.length < Calm.duckSpeed, centerAcceleration.length < Calm.acceleration, drift < Calm.drift else {
            return false
        }
        let wanted = Layout.make(count: count, core: busy)
        guard abs(layout.bubble - wanted.bubble) < Calm.layout, abs(layout.avatar - wanted.avatar) < Calm.layout, abs(layout.core - wanted.core) < Calm.layout else {
            return false
        }
        for mode in modes where abs(mode.va) >= Calm.modeSpeed || abs(mode.vb) >= Calm.modeSpeed {
            return false
        }
        for avatar in avatars {
            guard !avatar.leaving, abs(avatar.presence - 1) < Calm.presence,
                  abs(avatar.growth) < Calm.growth, avatar.velocity.length < Calm.avatarSpeed else {
                return false
            }
        }
        return true
    }

    package mutating func advance(_ elapsed: Double) {
        let elapsed = min(max(elapsed, 0), 0.1)
        let target = duckCenter
        var from = lastDuck ?? target
        let jump = Vector(dx: target.x - from.x, dy: target.y - from.y)
        let distance = jump.length
        if distance > AIDuckBubblePhysics.teleport {
            let keep = 40 / distance
            let shift = Vector(dx: jump.dx * (1 - keep), dy: jump.dy * (1 - keep))
            translate(shift)
            from = CGPoint(x: from.x + shift.dx, y: from.y + shift.dy)
        }
        if elapsed > 0 {
            let blend = CGFloat(min(1, elapsed * 14))
            duckVelocity.dx += ((target.x - from.x) / CGFloat(elapsed) - duckVelocity.dx) * blend
            duckVelocity.dy += ((target.y - from.y) / CGFloat(elapsed) - duckVelocity.dy) * blend
        }
        lastDuck = target
        accumulator += elapsed
        var steps = Int(accumulator / AIDuckBubblePhysics.substep)
        guard steps > 0 else {
            return
        }
        accumulator -= Double(steps) * AIDuckBubblePhysics.substep
        let travel = hypot(target.x - from.x, target.y - from.y)
        let cfl = Int((travel / 1.5).rounded(.up))
        let total = Double(steps) * AIDuckBubblePhysics.substep
        steps = min(AIDuckBubblePhysics.maxSubsteps, max(steps, cfl))
        maxStep = max(maxStep, steps)
        let h = total / Double(steps)
        for index in 1 ... steps {
            let fraction = CGFloat(index) / CGFloat(steps)
            duckCenter = CGPoint(x: from.x + (target.x - from.x) * fraction, y: from.y + (target.y - from.y) * fraction)
            step(h)
        }
        duckCenter = target
        updateOrder()
    }

    private mutating func translate(_ shift: Vector) {
        position.x += shift.dx
        position.y += shift.dy
        for index in nodes.indices {
            nodes[index].position.x += shift.dx
            nodes[index].position.y += shift.dy
        }
    }

    private mutating func updateOrder() {
        let wantsFront = position.z < 0
        guard wantsFront != front else {
            return
        }
        let center = projected
        let gap = hypot(center.x - duckCenter.x, center.y - duckCenter.y)
        if gap > radius + duckRadius - 2 {
            front = wantsFront
        }
    }

    package mutating func step(_ h: Double) {
        time += h
        let dt = CGFloat(h)
        orbit += orbitSpeed * h
        if orbit > 2 * .pi {
            orbit -= 2 * .pi
        }
        let goal: CGFloat = busy ? 1 : 0
        coreLevel += (goal - coreLevel) * CGFloat(1 - exp(-2.6 * h))
        let wanted = Layout.make(count: count, core: busy)
        let ease = CGFloat(1 - exp(-3.2 * h))
        layout = Layout(bubble: layout.bubble + (wanted.bubble - layout.bubble) * ease, avatar: layout.avatar + (wanted.avatar - layout.avatar) * ease, core: layout.core + (wanted.core - layout.core) * ease)
        let before = projected
        let target = self.target(at: orbit)
        let k: CGFloat = 55
        let c: CGFloat = 8.5
        var ax = k * (target.x - position.x) - c * (velocity.x - duckVelocity.dx)
        var ay = k * (target.y - position.y) - c * (velocity.y - duckVelocity.dy)
        var az = k * (target.z - position.z) - c * velocity.z
        let duckGap = (x: position.x - duckCenter.x, y: position.y - duckCenter.y, z: position.z)
        let duckDistance = max(0.001, (duckGap.x * duckGap.x + duckGap.y * duckGap.y + duckGap.z * duckGap.z).squareRoot())
        let clearance = duckRadius + layout.bubble * 0.9
        if duckDistance < clearance {
            let push = 260 * (clearance - duckDistance)
            ax += push * duckGap.x / duckDistance
            ay += push * duckGap.y / duckDistance
            az += push * duckGap.z / duckDistance
        }
        let accel = (ax * ax + ay * ay + az * az).squareRoot()
        let limit: CGFloat = 9000
        if accel > limit {
            ax *= limit / accel
            ay *= limit / accel
            az *= limit / accel
        }
        velocity.x += ax * dt
        velocity.y += ay * dt
        velocity.z += az * dt
        position.x += velocity.x * dt
        position.y += velocity.y * dt
        position.z += velocity.z * dt
        let lag = (x: position.x - target.x, y: position.y - target.y, z: position.z - target.z)
        let lagLength = (lag.x * lag.x + lag.y * lag.y + lag.z * lag.z).squareRoot()
        if lagLength > AIDuckBubblePhysics.leash {
            let f = AIDuckBubblePhysics.leash / lagLength
            position = (target.x + lag.x * f, target.y + lag.y * f, target.z + lag.z * f)
            let nx = lag.x / lagLength, ny = lag.y / lagLength, nz = lag.z / lagLength
            let outward = (velocity.x - duckVelocity.dx) * nx + (velocity.y - duckVelocity.dy) * ny + velocity.z * nz
            if outward > 0 {
                velocity.x -= outward * nx
                velocity.y -= outward * ny
                velocity.z -= outward * nz
            }
        }
        keepOnScreen()
        let center = projected
        let moved = Vector(dx: (center.x - before.x) / dt, dy: (center.y - before.y) / dt)
        let smoothing = CGFloat(1 - exp(-20 * h))
        centerAcceleration.dx += ((moved.dx - centerVelocity.dx) / dt - centerAcceleration.dx) * smoothing
        centerAcceleration.dy += ((moved.dy - centerVelocity.dy) / dt - centerAcceleration.dy) * smoothing
        centerVelocity = moved
        stepMembrane(dt, center: center)
        stepAvatars(dt)
    }

    private mutating func keepOnScreen() {
        let reach = radius * (1 + AIDuckBubblePhysics.maxDeformation) + 1
        let minX = NSMinX(bounds) + reach, maxX = NSMaxX(bounds) - reach
        if maxX > minX {
            if position.x < minX {
                position.x = minX
                velocity.x = max(velocity.x, 0)
            } else if position.x > maxX {
                position.x = maxX
                velocity.x = min(velocity.x, 0)
            }
        }
        let minY = NSMinY(bounds) + reach, maxY = NSMaxY(bounds) - reach
        let y = position.y + AIDuckBubblePhysics.tilt * position.z
        if maxY > minY {
            if y < minY {
                position.y += minY - y
                velocity.y = max(velocity.y, 0)
            } else if y > maxY {
                position.y -= y - maxY
                velocity.y = min(velocity.y, 0)
            }
        }
    }

    private mutating func stepMembrane(_ dt: CGFloat, center: CGPoint) {
        let a = centerAcceleration
        let drive = CGFloat(tanh(Double(a.length) / 5000))
        let heading = Double(atan2(a.dy, a.dx))
        let gains: [CGFloat] = [0.24, 0.1, 0.04]
        let phases: [Double] = [0, .pi, 0]
        let t = time
        let idle: [CGFloat] = [0.022, 0.016, 0.01]
        var total: CGFloat = 0
        for (index, order) in AIDuckBubblePhysics.modeOrders.enumerated() {
            let k = Double(order)
            let angle = k * (heading + phases[index])
            let wobble = idle[index] * CGFloat(sin(t * (0.7 + 0.31 * k) + k))
            let wobbleB = idle[index] * CGFloat(cos(t * (0.53 + 0.27 * k) + 2 * k))
            let targetA = gains[index] * drive * CGFloat(cos(angle)) + wobble
            let targetB = gains[index] * drive * CGFloat(sin(angle)) + wobbleB
            let omega = AIDuckBubblePhysics.modeFrequencies[index]
            let zeta: CGFloat = 0.24
            var mode = modes[index]
            mode.va += (-omega * omega * (mode.a - targetA) - 2 * zeta * omega * mode.va) * dt
            mode.vb += (-omega * omega * (mode.b - targetB) - 2 * zeta * omega * mode.vb) * dt
            mode.a += mode.va * dt
            mode.b += mode.vb * dt
            modes[index] = mode
            total += (mode.a * mode.a + mode.b * mode.b).squareRoot()
        }
        if total > AIDuckBubblePhysics.maxDeformation {
            let f = AIDuckBubblePhysics.maxDeformation / total
            for index in modes.indices {
                modes[index].a *= f
                modes[index].b *= f
                modes[index].va *= f
                modes[index].vb *= f
            }
        }
        let rho = radius
        let toDuck = Vector(dx: duckCenter.x - center.x, dy: duckCenter.y - center.y)
        let gap = toDuck.length
        let weight = max(0, 1 - abs(depth) / 0.5)
        let goal = max(0, min(0.4, (duckRadius + rho - gap) / max(1, rho))) * weight
        if goal > 0.001 {
            dentAngle = atan2(Double(toDuck.dy), Double(toDuck.dx))
        }
        dentVelocity += (-18 * 18 * (dent - goal) - 2 * 0.7 * 18 * dentVelocity) * dt
        dent = max(0, min(0.45, dent + dentVelocity * dt))
        for i in nodes.indices {
            let angle = AIDuckBubblePhysics.slot(i)
            let r = rho * shape(angle)
            nodes[i].position = CGPoint(x: center.x + r * CGFloat(cos(angle)), y: center.y + r * CGFloat(sin(angle)))
        }
    }

    func membraneRadius(at angle: Double) -> CGFloat {
        return layout.bubble * shape(angle)
    }

    func flow(at p: CGPoint) -> Vector {
        let layout = self.layout
        let r = max(1, layout.bubble)
        let k = CGFloat.pi / r
        let t = CGFloat(time)
        let omega = 0.32 + 0.9 * coreLevel
        let falloff = max(0, 1 - (p.x * p.x + p.y * p.y) / (r * r))
        var u = Vector(dx: -omega * p.y * falloff, dy: omega * p.x * falloff)
        let a1: CGFloat = 2.4 * r / .pi, a2: CGFloat = 1.6 * r / .pi
        let s1x = sin(k * p.x + 0.7 * t), c1x = cos(k * p.x + 0.7 * t)
        let s1y = sin(k * p.y - 0.5 * t + 1.3), c1y = cos(k * p.y - 0.5 * t + 1.3)
        let k2x = 1.7 * k, k2y = 1.3 * k
        let s2x = sin(k2x * p.x - 0.43 * t + 2.1), c2x = cos(k2x * p.x - 0.43 * t + 2.1)
        let s2y = sin(k2y * p.y + 0.61 * t), c2y = cos(k2y * p.y + 0.61 * t)
        let dpsiDy = a1 * s1x * c1y * k + a2 * s2x * c2y * k2y
        let dpsiDx = a1 * c1x * s1y * k + a2 * c2x * s2y * k2x
        let noise: CGFloat = 2.2
        u.dx += dpsiDy * noise
        u.dy -= dpsiDx * noise
        return u
    }

    private mutating func stepAvatars(_ dt: CGFloat) {
        let layout = self.layout
        let r = layout.avatar
        let s = max(0.01, scale)
        let tau: CGFloat = 0.5
        var slosh = Vector(dx: -0.6 * centerAcceleration.dx / s, dy: -0.6 * centerAcceleration.dy / s)
        let sloshLength = slosh.length
        if sloshLength > 2500 {
            slosh.dx *= 2500 / sloshLength
            slosh.dy *= 2500 / sloshLength
        }
        for index in avatars.indices {
            var avatar = avatars[index]
            if avatar.leaving {
                avatar.presence = max(0, avatar.presence - 5 * dt)
            } else {
                avatar.growth += ((1 - avatar.presence) * 90 - avatar.growth * 11) * dt
                avatar.presence += avatar.growth * dt
            }
            let u = flow(at: avatar.position)
            let anchor = home(index)
            var ax = (u.dx - avatar.velocity.dx) / tau + slosh.dx + 1.0 * (anchor.x - avatar.position.x)
            var ay = (u.dy - avatar.velocity.dy) / tau + slosh.dy + 1.0 * (anchor.y - avatar.position.y) + 2
            for other in avatars.indices where other != index {
                let dx = avatar.position.x - avatars[other].position.x
                let dy = avatar.position.y - avatars[other].position.y
                let distance = max(0.001, (dx * dx + dy * dy).squareRoot())
                let overlap = r * (avatar.presence + avatars[other].presence) + 1.5 - distance
                if overlap > 0 {
                    ax += 40 * overlap * dx / distance
                    ay += 40 * overlap * dy / distance
                }
            }
            if layout.core > 0 {
                let distance = max(0.001, (avatar.position.x * avatar.position.x + avatar.position.y * avatar.position.y).squareRoot())
                let keep = layout.core + r + 1.5
                if distance < keep {
                    ax += 50 * (keep - distance) * avatar.position.x / distance
                    ay += 50 * (keep - distance) * avatar.position.y / distance
                }
            }
            let distance = max(0.001, (avatar.position.x * avatar.position.x + avatar.position.y * avatar.position.y).squareRoot())
            let wall = membraneRadius(at: atan2(Double(avatar.position.y), Double(avatar.position.x))) * Layout.wall - r
            if distance > wall {
                let excess = distance - wall
                ax -= 60 * excess * avatar.position.x / distance
                ay -= 60 * excess * avatar.position.y / distance
            }
            avatar.velocity.dx += ax * dt
            avatar.velocity.dy += ay * dt
            let speed = avatar.velocity.length
            if speed > 240 {
                avatar.velocity.dx *= 240 / speed
                avatar.velocity.dy *= 240 / speed
            }
            avatar.position.x += avatar.velocity.dx * dt
            avatar.position.y += avatar.velocity.dy * dt
            let tangential = (avatar.velocity.dy * avatar.position.x - avatar.velocity.dx * avatar.position.y) / max(1, distance)
            let goalAngle = 0.12 * CGFloat(sin(time * 0.6 + avatar.phase)) - tangential * 0.004
            avatar.spin += ((goalAngle - avatar.angle) * 6 - avatar.spin * 3) * dt
            avatar.angle += avatar.spin * dt
            avatars[index] = avatar
        }
        for i in avatars.indices {
            for j in avatars.indices where j > i {
                let dx = avatars[j].position.x - avatars[i].position.x
                let dy = avatars[j].position.y - avatars[i].position.y
                let distance = max(0.001, (dx * dx + dy * dy).squareRoot())
                let overlap = r * (avatars[i].presence + avatars[j].presence) + 0.5 - distance
                if overlap > 0 {
                    let fx = dx / distance * overlap * 0.1
                    let fy = dy / distance * overlap * 0.1
                    avatars[i].position.x -= fx
                    avatars[i].position.y -= fy
                    avatars[j].position.x += fx
                    avatars[j].position.y += fy
                }
            }
        }
        for index in avatars.indices {
            var avatar = avatars[index]
            if layout.core > 0 {
                let distance = max(0.001, (avatar.position.x * avatar.position.x + avatar.position.y * avatar.position.y).squareRoot())
                let keep = layout.core + r + 0.5
                if distance < keep {
                    let f = 1 + (keep / distance - 1) * 0.25
                    avatar.position.x *= f
                    avatar.position.y *= f
                }
            }
            let distance = (avatar.position.x * avatar.position.x + avatar.position.y * avatar.position.y).squareRoot()
            let limit = max(0, membraneRadius(at: atan2(Double(avatar.position.y), Double(avatar.position.x))) * 0.985 - r)
            if distance > limit, distance > 0.001 {
                avatar.position.x *= limit / distance
                avatar.position.y *= limit / distance
                let nx = avatar.position.x / max(0.001, limit), ny = avatar.position.y / max(0.001, limit)
                let outward = avatar.velocity.dx * nx + avatar.velocity.dy * ny
                if outward > 0 {
                    avatar.velocity.dx -= outward * nx
                    avatar.velocity.dy -= outward * ny
                }
            }
            avatars[index] = avatar
        }
        avatars.removeAll { $0.leaving && $0.presence <= 0.001 }
    }
}
