import Foundation
import CoreGraphics

public struct LegacyBubblePhysics {
    struct Body {
        var position: CGPoint
        var velocity: CGVector
        let radius: CGFloat
        let mass: CGFloat
        let phase: Double
    }

    struct Node {
        var position: CGPoint
        var velocity: CGVector
    }

    static let substep: Double = 1.0 / 240.0
    static let maxBodySpeed: CGFloat = 360
    static let maxNodeSpeed: CGFloat = 900

    private(set) var nodes: [Node]
    private(set) var bodies: [Body]
    let restRadius: CGFloat
    let restArea: CGFloat
    let restEdge: CGFloat
    var duckCenter: CGPoint
    var duckRadius: CGFloat
    var preferredAngle: Double
    private(set) var time: Double = 0
    private var accumulator: Double = 0
    private var random: UInt64
    private var nextKick: Double
    private var lastDuck: CGPoint?
    private(set) var duckVelocity = CGVector.zero

    var springStiffness: CGFloat = 900
    var springDamping: CGFloat = 9
    var pressureStiffness: CGFloat = 26
    var roundness: CGFloat = 60
    var anchorStiffness: CGFloat = 20
    var orbitStiffness: CGFloat = 9
    var anchorDamping: CGFloat = 5
    var nodeDamping: CGFloat = 2.2
    var bodyDamping: CGFloat = 0.9
    var restitution: CGFloat = 0.82
    var gap: CGFloat = 6
    var bending: CGFloat = 140
    var carry: CGFloat = 3.5

    init(duckCenter: CGPoint, duckRadius: CGFloat, radii: [CGFloat], preferredAngle: Double = .pi * 0.25, nodeCount: Int = 32, seed: UInt64 = 0x5eed) {
        self.duckCenter = duckCenter
        self.duckRadius = duckRadius
        self.preferredAngle = preferredAngle
        let packed = radii.reduce(CGFloat(0)) { $0 + $1 * $1 }
        let radius = max(34, (packed * 3.4).squareRoot())
        self.restRadius = radius
        let count = max(12, nodeCount)
        self.restEdge = 2 * radius * CGFloat(sin(Double.pi / Double(count)))
        self.restArea = CGFloat(count) / 2 * radius * radius * CGFloat(sin(2 * Double.pi / Double(count)))
        self.random = seed == 0 ? 1 : seed
        self.nextKick = 0.9
        let center = LegacyBubblePhysics.anchor(duckCenter: duckCenter, duckRadius: duckRadius, radius: radius, gap: gap, angle: preferredAngle)
        self.nodes = (0 ..< count).map { index in
            let angle = Double(index) / Double(count) * 2 * .pi
            return Node(position: CGPoint(x: center.x + radius * CGFloat(cos(angle)), y: center.y + radius * CGFloat(sin(angle))), velocity: .zero)
        }
        var placed: [Body] = []
        for (index, bodyRadius) in radii.enumerated() {
            let angle = Double(index) * 2.399963
            let distance = radii.count == 1 ? 0 : (radius - bodyRadius) * 0.55 * CGFloat((Double(index) + 0.5) / Double(radii.count)).squareRoot()
            placed.append(Body(position: CGPoint(x: center.x + distance * CGFloat(cos(angle)), y: center.y + distance * CGFloat(sin(angle))), velocity: .zero, radius: bodyRadius, mass: bodyRadius * bodyRadius / 100, phase: Double(index) * 1.7 + 0.3))
        }
        self.bodies = placed
    }

    static func anchor(duckCenter: CGPoint, duckRadius: CGFloat, radius: CGFloat, gap: CGFloat, angle: Double) -> CGPoint {
        let distance = duckRadius + radius + gap
        return CGPoint(x: duckCenter.x + distance * CGFloat(cos(angle)), y: duckCenter.y + distance * CGFloat(sin(angle)))
    }

    var centroid: CGPoint {
        var x: CGFloat = 0
        var y: CGFloat = 0
        for node in nodes {
            x += node.position.x
            y += node.position.y
        }
        return CGPoint(x: x / CGFloat(nodes.count), y: y / CGFloat(nodes.count))
    }

    var area: CGFloat {
        var sum: CGFloat = 0
        for index in nodes.indices {
            let a = nodes[index].position
            let b = nodes[(index + 1) % nodes.count].position
            sum += a.x * b.y - b.x * a.y
        }
        return sum / 2
    }

    var kineticEnergy: CGFloat {
        let bodyEnergy = bodies.reduce(CGFloat(0)) { $0 + 0.5 * $1.mass * ($1.velocity.dx * $1.velocity.dx + $1.velocity.dy * $1.velocity.dy) }
        let nodeEnergy = nodes.reduce(CGFloat(0)) { $0 + 0.5 * ($1.velocity.dx * $1.velocity.dx + $1.velocity.dy * $1.velocity.dy) }
        return bodyEnergy + nodeEnergy
    }

    var targetAngle: Double {
        return preferredAngle + 0.32 * sin(time * 0.43) + 0.12 * sin(time * 1.13 + 0.7)
    }

    var targetAnchor: CGPoint {
        return LegacyBubblePhysics.anchor(duckCenter: duckCenter, duckRadius: duckRadius, radius: restRadius, gap: gap, angle: targetAngle)
    }

    func contains(_ point: CGPoint) -> Bool {
        var inside = false
        var j = nodes.count - 1
        for i in nodes.indices {
            let a = nodes[i].position
            let b = nodes[j].position
            if (a.y > point.y) != (b.y > point.y), point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    mutating func kick(_ index: Int, velocity: CGVector) {
        guard bodies.indices.contains(index) else {
            return
        }
        bodies[index].velocity = velocity
    }

    mutating func advance(_ elapsed: Double) {
        if let lastDuck, elapsed > 0 {
            let blend = CGFloat(min(1, elapsed * 12))
            duckVelocity.dx += ((duckCenter.x - lastDuck.x) / CGFloat(elapsed) - duckVelocity.dx) * blend
            duckVelocity.dy += ((duckCenter.y - lastDuck.y) / CGFloat(elapsed) - duckVelocity.dy) * blend
        }
        let target = duckCenter
        let from = lastDuck ?? target
        lastDuck = target
        accumulator += min(max(elapsed, 0), 0.1)
        let steps = Int(accumulator / LegacyBubblePhysics.substep)
        guard steps > 0 else {
            return
        }
        for index in 1 ... steps {
            accumulator -= LegacyBubblePhysics.substep
            let fraction = CGFloat(index) / CGFloat(steps)
            duckCenter = CGPoint(x: from.x + (target.x - from.x) * fraction, y: from.y + (target.y - from.y) * fraction)
            step(LegacyBubblePhysics.substep)
        }
        duckCenter = target
        if isTangled {
            untangle()
        }
    }

    var isTangled: Bool {
        func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
            return (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        let count = nodes.count
        for i in 0 ..< count {
            let a = nodes[i].position
            let b = nodes[(i + 1) % count].position
            for j in stride(from: i + 2, to: count, by: 1) where !(i == 0 && j == count - 1) {
                let c = nodes[j].position
                let d = nodes[(j + 1) % count].position
                if cross(a, b, c) * cross(a, b, d) < 0, cross(c, d, a) * cross(c, d, b) < 0 {
                    return true
                }
            }
        }
        return false
    }

    private(set) var untangled = 0

    private mutating func untangle() {
        untangled += 1
        let center = centroid
        let count = nodes.count
        var velocity = CGVector.zero
        for node in nodes {
            velocity.dx += node.velocity.dx / CGFloat(count)
            velocity.dy += node.velocity.dy / CGFloat(count)
        }
        for index in nodes.indices {
            let angle = Double(index) / Double(count) * 2 * .pi
            nodes[index].position = CGPoint(x: center.x + restRadius * 0.92 * CGFloat(cos(angle)), y: center.y + restRadius * 0.92 * CGFloat(sin(angle)))
            nodes[index].velocity = velocity
        }
        separateFromDuck()
        for index in bodies.indices where !contains(bodies[index].position) {
            bodies[index].position = center
        }
    }

    private mutating func nextRandom() -> Double {
        random ^= random << 13
        random ^= random >> 7
        random ^= random << 17
        return Double(random % 1_000_000) / 1_000_000
    }

    mutating func step(_ h: Double) {
        time += h
        let dt = CGFloat(h)
        let count = nodes.count
        var forces = [CGVector](repeating: .zero, count: count)
        let center = centroid
        var centerVelocity = CGVector.zero
        for node in nodes {
            centerVelocity.dx += node.velocity.dx
            centerVelocity.dy += node.velocity.dy
        }
        centerVelocity.dx /= CGFloat(count)
        centerVelocity.dy /= CGFloat(count)
        let currentArea = area
        let pressure = pressureStiffness * (restArea - currentArea) / restArea * restRadius
        let anchor = targetAnchor
        var pull = CGVector(dx: anchorStiffness * (anchor.x - center.x) - anchorDamping * (centerVelocity.dx - duckVelocity.dx), dy: anchorStiffness * (anchor.y - center.y) - anchorDamping * (centerVelocity.dy - duckVelocity.dy))
        let around = atan2(Double(center.y - duckCenter.y), Double(center.x - duckCenter.x))
        var turn = targetAngle - around
        while turn > .pi { turn -= 2 * .pi }
        while turn < -.pi { turn += 2 * .pi }
        let orbit = orbitStiffness * CGFloat(turn) * (duckRadius + restRadius + gap)
        pull.dx += orbit * CGFloat(-sin(around))
        pull.dy += orbit * CGFloat(cos(around))
        for i in 0 ..< count {
            let j = (i + 1) % count
            let a = nodes[i]
            let b = nodes[j]
            let dx = b.position.x - a.position.x
            let dy = b.position.y - a.position.y
            let length = max(0.0001, (dx * dx + dy * dy).squareRoot())
            let ux = dx / length
            let uy = dy / length
            let relative = (b.velocity.dx - a.velocity.dx) * ux + (b.velocity.dy - a.velocity.dy) * uy
            let magnitude = springStiffness * (length - restEdge) + springDamping * relative
            forces[i].dx += magnitude * ux
            forces[i].dy += magnitude * uy
            forces[j].dx -= magnitude * ux
            forces[j].dy -= magnitude * uy
            let normal = CGVector(dx: uy, dy: -ux)
            forces[i].dx += pressure * normal.dx * length / 2
            forces[i].dy += pressure * normal.dy * length / 2
            forces[j].dx += pressure * normal.dx * length / 2
            forces[j].dy += pressure * normal.dy * length / 2
        }
        for i in 0 ..< count {
            let p = nodes[i].position
            let rx = p.x - center.x
            let ry = p.y - center.y
            let distance = max(0.0001, (rx * rx + ry * ry).squareRoot())
            let radial = roundness * (restRadius - distance)
            let previous = nodes[(i - 1 + count) % count].position
            let next = nodes[(i + 1) % count].position
            forces[i].dx += radial * rx / distance + pull.dx + bending * ((previous.x + next.x) / 2 - p.x)
            forces[i].dy += radial * ry / distance + pull.dy + bending * ((previous.y + next.y) / 2 - p.y)
        }
        let nodeDecay = CGFloat(exp(-Double(nodeDamping) * h))
        for i in 0 ..< count {
            var node = nodes[i]
            node.velocity.dx = (node.velocity.dx + forces[i].dx * dt) * nodeDecay
            node.velocity.dy = (node.velocity.dy + forces[i].dy * dt) * nodeDecay
            LegacyBubblePhysics.clamp(&node.velocity, LegacyBubblePhysics.maxNodeSpeed)
            node.position.x += node.velocity.dx * dt
            node.position.y += node.velocity.dy * dt
            nodes[i] = node
        }
        separateFromDuck()
        for i in 0 ..< count {
            var node = nodes[i]
            let ox = node.position.x - duckCenter.x
            let oy = node.position.y - duckCenter.y
            let distance = max(0.0001, (ox * ox + oy * oy).squareRoot())
            let minimum = duckRadius + 2
            if distance < minimum {
                let nx = ox / distance
                let ny = oy / distance
                node.position = CGPoint(x: duckCenter.x + nx * minimum, y: duckCenter.y + ny * minimum)
                let inward = (node.velocity.dx - duckVelocity.dx) * nx + (node.velocity.dy - duckVelocity.dy) * ny
                if inward < 0 {
                    node.velocity.dx -= 1.4 * inward * nx
                    node.velocity.dy -= 1.4 * inward * ny
                }
            }
            nodes[i] = node
        }
        if time >= nextKick, !bodies.isEmpty {
            let index = Int(nextRandom() * Double(bodies.count)) % bodies.count
            let angle = nextRandom() * 2 * .pi
            let speed = CGFloat(110 + nextRandom() * 110)
            bodies[index].velocity.dx += speed * CGFloat(cos(angle))
            bodies[index].velocity.dy += speed * CGFloat(sin(angle))
            nextKick = time + 1.1 + nextRandom() * 1.6
        }
        let bodyDecay = CGFloat(exp(-Double(bodyDamping) * h))
        let middle = centroid
        for index in bodies.indices {
            var body = bodies[index]
            let wander = CGVector(dx: CGFloat(sin(time * 0.9 + body.phase) + 0.5 * sin(time * 2.3 + body.phase * 1.7)), dy: CGFloat(cos(time * 0.7 + body.phase * 1.3) + 0.5 * sin(time * 1.9 + body.phase)))
            let home = CGVector(dx: middle.x - body.position.x, dy: middle.y - body.position.y)
            let drift = CGVector(dx: (centerVelocity.dx - body.velocity.dx) * carry, dy: (centerVelocity.dy - body.velocity.dy) * carry)
            body.velocity.dx = (body.velocity.dx + (wander.dx * 26 + home.dx * 1.2 + pull.dx + drift.dx) * dt) * bodyDecay
            body.velocity.dy = (body.velocity.dy + (wander.dy * 26 + home.dy * 1.2 + 6 + pull.dy + drift.dy) * dt) * bodyDecay
            LegacyBubblePhysics.clamp(&body.velocity, LegacyBubblePhysics.maxBodySpeed)
            body.position.x += body.velocity.dx * dt
            body.position.y += body.velocity.dy * dt
            bodies[index] = body
        }
        for i in bodies.indices {
            for j in bodies.indices where j > i {
                collide(i, j)
            }
        }
        for index in bodies.indices {
            containBody(index)
        }
    }

    private mutating func separateFromDuck() {
        let center = centroid
        var dx = center.x - duckCenter.x
        var dy = center.y - duckCenter.y
        var distance = (dx * dx + dy * dy).squareRoot()
        let minimum = duckRadius + 2 + restRadius * 0.84
        guard distance < minimum else {
            return
        }
        if distance < 0.001 {
            dx = CGFloat(cos(targetAngle))
            dy = CGFloat(sin(targetAngle))
            distance = 1
        }
        let nx = dx / distance
        let ny = dy / distance
        let shift = minimum - distance
        for i in nodes.indices {
            nodes[i].position.x += nx * shift
            nodes[i].position.y += ny * shift
            let relative = (nodes[i].velocity.dx - duckVelocity.dx) * nx + (nodes[i].velocity.dy - duckVelocity.dy) * ny
            if relative < 0 {
                nodes[i].velocity.dx -= relative * nx
                nodes[i].velocity.dy -= relative * ny
            }
        }
        for i in bodies.indices {
            bodies[i].position.x += nx * shift
            bodies[i].position.y += ny * shift
        }
    }

    private mutating func collide(_ i: Int, _ j: Int) {
        var a = bodies[i]
        var b = bodies[j]
        let dx = b.position.x - a.position.x
        let dy = b.position.y - a.position.y
        let distance = max(0.0001, (dx * dx + dy * dy).squareRoot())
        let overlap = a.radius + b.radius - distance
        guard overlap > 0 else {
            return
        }
        let nx = dx / distance
        let ny = dy / distance
        let inverseA = 1 / a.mass
        let inverseB = 1 / b.mass
        let share = overlap / (inverseA + inverseB)
        a.position.x -= nx * share * inverseA
        a.position.y -= ny * share * inverseA
        b.position.x += nx * share * inverseB
        b.position.y += ny * share * inverseB
        let approach = (b.velocity.dx - a.velocity.dx) * nx + (b.velocity.dy - a.velocity.dy) * ny
        if approach < 0 {
            let impulse = -(1 + restitution) * approach / (inverseA + inverseB)
            a.velocity.dx -= impulse * inverseA * nx
            a.velocity.dy -= impulse * inverseA * ny
            b.velocity.dx += impulse * inverseB * nx
            b.velocity.dy += impulse * inverseB * ny
        }
        bodies[i] = a
        bodies[j] = b
    }

    private mutating func containBody(_ index: Int) {
        var body = bodies[index]
        let count = nodes.count
        let middle = centroid
        if !contains(body.position) {
            let dx = middle.x - body.position.x
            let dy = middle.y - body.position.y
            let distance = max(0.0001, (dx * dx + dy * dy).squareRoot())
            let step = min(distance, body.radius)
            body.position.x += dx / distance * step
            body.position.y += dy / distance * step
        }
        for i in 0 ..< count {
            let j = (i + 1) % count
            let a = nodes[i].position
            let b = nodes[j].position
            let ex = b.x - a.x
            let ey = b.y - a.y
            let lengthSquared = max(0.0001, ex * ex + ey * ey)
            let t = max(0, min(1, ((body.position.x - a.x) * ex + (body.position.y - a.y) * ey) / lengthSquared))
            let q = CGPoint(x: a.x + ex * t, y: a.y + ey * t)
            let gx = body.position.x - q.x
            let gy = body.position.y - q.y
            guard gx * gx + gy * gy < body.radius * body.radius else {
                continue
            }
            let length = lengthSquared.squareRoot()
            let inward = CGVector(dx: -ey / length, dy: ex / length)
            let separation = (body.position.x - q.x) * inward.dx + (body.position.y - q.y) * inward.dy
            let penetration = body.radius - separation
            guard penetration > 0 else {
                continue
            }
            let nodeShare: CGFloat = 0.6
            body.position.x += inward.dx * penetration * (1 - nodeShare)
            body.position.y += inward.dy * penetration * (1 - nodeShare)
            let push = penetration * nodeShare
            nodes[i].position.x -= inward.dx * push * (1 - t)
            nodes[i].position.y -= inward.dy * push * (1 - t)
            nodes[j].position.x -= inward.dx * push * t
            nodes[j].position.y -= inward.dy * push * t
            let normalSpeed = body.velocity.dx * inward.dx + body.velocity.dy * inward.dy
            if normalSpeed < 0 {
                let transfer = -normalSpeed * body.mass / (body.mass + 2)
                body.velocity.dx -= (1 + restitution * 0.7) * normalSpeed * inward.dx
                body.velocity.dy -= (1 + restitution * 0.7) * normalSpeed * inward.dy
                nodes[i].velocity.dx -= inward.dx * transfer * (1 - t) * 2
                nodes[i].velocity.dy -= inward.dy * transfer * (1 - t) * 2
                nodes[j].velocity.dx -= inward.dx * transfer * t * 2
                nodes[j].velocity.dy -= inward.dy * transfer * t * 2
            }
        }
        bodies[index] = body
    }

    private static func clamp(_ velocity: inout CGVector, _ limit: CGFloat) {
        let speed = (velocity.dx * velocity.dx + velocity.dy * velocity.dy).squareRoot()
        if speed > limit {
            velocity.dx *= limit / speed
            velocity.dy *= limit / speed
        }
    }
}
