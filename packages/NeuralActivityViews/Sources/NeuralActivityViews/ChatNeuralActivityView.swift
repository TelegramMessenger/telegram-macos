import Cocoa
import QuartzCore
import simd

struct ChatNeuralFrame {
    var particles: [SIMD4<Float>] = []
    var segments: [SIMD4<Float>] = []
    var segmentInfo: [SIMD4<Float>] = []
    var rings: [SIMD4<Float>] = []
    var ringInfo: [SIMD4<Float>] = []
    var core = SIMD4<Float>(0, 0, 0, 0)
    var disk = SIMD4<Float>(0, 0, 0, 0)
    var mark = SIMD4<Float>(0, 0, 0, 0)
    var time: Float = 0
    var flare = SIMD4<Float>(0, 0, 0, 0)
    var glints: [SIMD4<Float>] = []
    var glintInfo: [SIMD4<Float>] = []
    var sprites: [SIMD4<Float>] = []
    var bound: Float = 0
}

struct ChatNeuralCloud {
    private struct Particle {
        let base: SIMD3<Float>
        let axis: SIMD3<Float>
        let speed: Float
        let twinkle: Float
        let size: Float
        var offset = SIMD3<Float>(0, 0, 0)
        var velocity = SIMD3<Float>(0, 0, 0)
    }

    private struct Strike {
        let from: Int
        let to: Int
        let start: Double
        let seed: UInt64
        var tether: Int?
        var landed = false
    }

    private struct Grab {
        let index: Int
        let origin: SIMD2<Float>
        let click: SIMD2<Float>
        var target: SIMD2<Float>
    }

    private struct Burst {
        let start: Double
        var banged = false
        var pulsed = false
        var strands = 0
    }

    private struct Rider {
        var position: SIMD2<Float>
        var velocity: SIMD2<Float>
        let size: Float
        let reach: Float
        let turn: Float
        var angle: Float
        let stiffness: Float
    }

    private struct Strand {
        let start: Float
        let launch: SIMD2<Float>
        let width: Float
        let shade: Float
        let head: Float
        let lead: Bool
        let target: Int
        var position = SIMD2<Float>(0, 0)
        var velocity = SIMD2<Float>(0, 0)
        var trail: [SIMD2<Float>] = []
        var flying = false
        var inside: Float = 0
    }

    private struct Mote {
        var position: SIMD2<Float>
        var velocity: SIMD2<Float>
        var age: Float = 0
        let life: Float
        let size: Float
        let shade: Float
        var target: Int?
        var delay: Float = 0
    }

    private struct Boom {
        let neuron: Int
        let start: Double
        let strength: Float
        let seed: Float
    }

    static let particleCount = 90
    static let neuronCount = 12
    static let strikeLife = 0.36
    static let boomLife = 0.7
    static let morphPlaybackRate = 1.08
    static let morphDuration = 3.25 / morphPlaybackRate
    static let waveSpeed: Float = 2.4
    static let waveBand: Float = 0.16
    static let burstPull: Float = 4.4
    static let bandLength: Float = 0.75
    static let collapse = 0.32
    static let formDelay: Float = 0.16
    static let revealAt: Float = 0.9
    static let revealDuration: Float = 0.35
    static let homingPerParticle = 4
    static let freeMotes = 440
    static let strandCount = 150
    static let strandTrail = 13
    static let well: Float = 1.5e8
    static let capture: Float = 46
    static let boltLimit = 18

    private var particles: [Particle] = []
    private let neurons: [Int]
    private var links: [[Int]] = []
    private var charge: [Float]
    private var strikes: [Strike] = []
    private var booms: [Boom] = []
    private var queued: [(neuron: Int, at: Double)] = []
    private var kick: Float = 0
    private var lastTime: Double?
    private var nextStrike = 0.25
    private var random: UInt64
    private struct Morph {
        let start: Double
        let radius: Float
        let seed: UInt64
    }

    private var morph: Morph?
    private var grab: Grab?
    private var burst: Burst?
    private var tension: Float = 0
    private var hum: Float = 0
    private var strain = SIMD3<Float>(1, 0, 0)
    private var source: Int?
    private var sparks: [Mote] = []
    private var motes: [Mote] = []
    private var emitDebt: Float = 0
    private var riders: [Rider] = []
    private var strands: [Strand] = []
    private var cursor: SIMD2<Float>?
    private var torn: [Int] = []
    private var warp: Double = 0
    private var burstCount = 0
    private var tearCount = 0
    private var landCount = 0
    var quiet = false
    var side: Float?
    var reach: Float?
    var anchor: SIMD2<Float>?

    private func heart(_ size: NSSize) -> SIMD2<Float> {
        return anchor ?? SIMD2(Float(size.width) / 2, Float(size.height) / 2)
    }

    init(seed: UInt64) {
        var state = seed | 1
        func value() -> Float {
            state = ChatNeuralCloud.hash(state)
            return ChatNeuralCloud.unit(state)
        }
        let golden = Float.pi * (3 - sqrt(5))
        let neurons = (0 ..< ChatNeuralCloud.neuronCount).map { $0 * ChatNeuralCloud.particleCount / ChatNeuralCloud.neuronCount + 3 }
        let neuronSet = Set(neurons)
        var particles: [Particle] = []
        for index in 0 ..< ChatNeuralCloud.particleCount {
            let y = 1 - (Float(index) + 0.5) / Float(ChatNeuralCloud.particleCount) * 2
            let ring = sqrt(max(0, 1 - y * y))
            let angle = golden * Float(index)
            let isNeuron = neuronSet.contains(index)
            let depth = isNeuron ? 0.45 + value() * 0.35 : pow(value(), 0.45) * 0.95 + 0.05
            let axis = simd_normalize(SIMD3<Float>(value() - 0.5, 1.6 + value(), value() - 0.5))
            let speed = (0.35 + value() * 0.75) * (isNeuron ? 0.55 : 1)
            particles.append(Particle(base: SIMD3(cos(angle) * ring, y, sin(angle) * ring) * depth, axis: axis, speed: speed, twinkle: value() * .pi * 2, size: 0.65 + value() * 0.7))
        }
        let rest = neurons.map { particles[$0].base }
        self.particles = particles
        self.neurons = neurons
        self.links = rest.indices.map { index in
            rest.indices.filter { $0 != index }.sorted { simd_distance(rest[$0], rest[index]) < simd_distance(rest[$1], rest[index]) }.prefix(5).map { $0 }
        }
        self.charge = Array(repeating: 0, count: ChatNeuralCloud.neuronCount)
        self.random = state
    }

    private static func hash(_ value: UInt64) -> UInt64 {
        var x = value &+ 0x9E3779B97F4A7C15
        x = (x ^ (x >> 30)) &* 0xBF58476D1CE4E5B9
        x = (x ^ (x >> 27)) &* 0x94D049BB133111EB
        return x ^ (x >> 31)
    }

    private static func unit(_ value: UInt64) -> Float {
        return Float(value >> 40) / Float(1 << 24)
    }

    private mutating func nextValue() -> Float {
        random = ChatNeuralCloud.hash(random)
        return ChatNeuralCloud.unit(random)
    }

    private mutating func strike(from: Int, at time: Double) {
        let options = links[from]
        let to = options[min(options.count - 1, Int(nextValue() * Float(options.count)))]
        random = ChatNeuralCloud.hash(random)
        strikes.append(Strike(from: from, to: to, start: time, seed: random))
        charge[from] = max(charge[from], 0.5)
    }

    private mutating func boom(_ neuron: Int, at time: Double) {
        let strength = 0.75 + nextValue() * 0.5
        booms.append(Boom(neuron: neuron, start: time, strength: strength, seed: nextValue()))
        charge[neuron] = 1
        kick = min(1, kick + 0.6 * strength)
        if queued.count < 3, nextValue() < 0.62 {
            queued.append((neuron, time + 0.05 + Double(nextValue()) * 0.17))
        }
    }

    mutating func excite(at time: Double) {
        guard morph == nil else {
            return
        }
        for _ in 0 ..< 3 {
            boom(Int(nextValue() * Float(neurons.count)) % neurons.count, at: time)
        }
        kick = 1
    }

    mutating func beginMorph(at time: Double, radius: Float) {
        guard morph == nil else {
            return
        }
        random = ChatNeuralCloud.hash(random)
        morph = Morph(start: time, radius: radius, seed: random)
        queued.removeAll()
    }

    var engaged: Bool {
        return grab != nil || burst != nil || tension > 0.03 || !sparks.isEmpty || !riders.isEmpty
    }

    var bursts: Int {
        return burstCount
    }

    var tears: Int {
        return tearCount
    }

    var landings: Int {
        return landCount
    }

    private func span(_ size: NSSize) -> Float {
        return side ?? Float(min(size.width, size.height))
    }

    private func effect(_ size: NSSize) -> Float {
        return reach ?? span(size)
    }

    mutating func grab(at point: SIMD2<Float>, time: Double, size: NSSize) -> Bool {
        guard morph == nil, burst == nil, size.width > 0, size.height > 0 else {
            return false
        }
        let spots = places(time: time)
        var best: (index: Int, point: SIMD2<Float>, distance: Float)?
        for index in particles.indices {
            let seen = project(spots[index], size: size, time: time).point
            let distance = simd_distance(seen, point)
            if distance < (best?.distance ?? .greatestFiniteMagnitude) {
                best = (index, seen, distance)
            }
        }
        guard let best, best.distance < span(size) * 0.6 else {
            return false
        }
        let center = heart(size)
        grab = Grab(index: best.index, origin: best.point - center, click: point - center, target: point - center)
        cursor = point - center
        source = best.index
        let nearest = neuron(near: best.index)
        booms.append(Boom(neuron: nearest, start: time, strength: 0.42, seed: nextValue()))
        charge[nearest] = 1
        kick = max(kick, 0.5)
        return true
    }

    private func neuron(near index: Int) -> Int {
        let spot = particles[index].base
        return neurons.indices.min { simd_distance(particles[neurons[$0]].base, spot) < simd_distance(particles[neurons[$1]].base, spot) } ?? 0
    }

    private func pull(_ held: Grab, size: NSSize) -> Float {
        return simd_distance(held.target, held.click) / max(1, effect(size) * 0.36 * ChatNeuralCloud.burstPull)
    }

    mutating func drag(to point: SIMD2<Float>, size: NSSize) -> Float? {
        let spot = point - heart(size)
        if grab != nil || burst != nil {
            cursor = spot
        }
        guard var held = grab else {
            return nil
        }
        held.target = spot
        grab = held
        return pull(held, size: size)
    }

    mutating func calm() {
        grab = nil
        burst = nil
        source = nil
        cursor = nil
        tension = 0
        emitDebt = 0
        sparks.removeAll()
        motes.removeAll()
        riders.removeAll()
        strands.removeAll()
        torn.removeAll()
        for index in particles.indices {
            particles[index].offset = SIMD3(0, 0, 0)
            particles[index].velocity = SIMD3(0, 0, 0)
        }
    }

    mutating func release(at time: Double) {
        guard let held = grab else {
            return
        }
        grab = nil
        cursor = nil
        guard burst == nil, tension > 0.1 else {
            return
        }
        let nearest = neuron(near: held.index)
        booms.append(Boom(neuron: nearest, start: time, strength: 0.5 + tension * 0.7, seed: nextValue()))
        charge[nearest] = 1
        kick = max(kick, tension)
    }

    private mutating func collapse(at time: Double) {
        burst = Burst(start: time)
        grab = nil
        queued.removeAll()
        for index in charge.indices {
            charge[index] = 1
        }
        kick = 1
    }

    private mutating func tear(_ held: Grab, at time: Double, size: NSSize) {
        tearCount += 1
        let scale = effect(size) / 116
        let unit = sqrt(span(size) / 20)
        let center = heart(size)
        let spots = places(time: time)
        let home = rest(held.index, time: time)
        var near: [(index: Int, gap: Float)] = []
        for index in particles.indices where index != held.index {
            let gap: Float = simd_distance(rest(index, time: time), home)
            if gap < 0.62 {
                near.append((index: index, gap: gap))
            }
        }
        near.sort { $0.gap < $1.gap }
        var tornList: [Int] = [held.index]
        for item in near.prefix(6) {
            tornList.append(item.index)
        }
        torn = tornList
        let knot = project(spots[held.index], size: size, time: time).point - center
        let root = project(home, size: size, time: time).point - center
        let way = knot - root
        let length = simd_length(way)
        let heading = length > 1 ? way / length : SIMD2<Float>(1, 0)
        for (order, index) in torn.enumerated() {
            let lead = order == 0
            let from = project(spots[index], size: size, time: time).point - center
            let push = heading * ((lead ? 520 : 260 + nextValue() * 260) * scale)
            riders.append(Rider(position: from, velocity: push, size: lead ? 1.15 * unit : (0.34 + nextValue() * 0.3) * unit, reach: lead ? 0 : 0.3 + nextValue() * 0.7, turn: (nextValue() < 0.5 ? -1 : 1) * (2 + nextValue() * 3), angle: nextValue() * 2 * .pi, stiffness: lead ? 230 : 110 + nextValue() * 90))
        }
        if length > 1 {
            let normal = SIMD2(-heading.y, heading.x)
            for _ in 0 ..< 36 {
                let along = nextValue()
                let side: Float = nextValue() < 0.5 ? -1 : 1
                let lean = (nextValue() - 0.5) * 1.5
                let speed = (40 + pow(nextValue(), 1.5) * 250) * scale
                sparks.append(Mote(position: root + way * along, velocity: (normal * side + heading * lean) * speed, life: 0.2 + nextValue() * 0.36, size: (0.4 + nextValue() * 0.75) * scale, shade: nextValue() < 0.34 ? 0.55 : 1))
            }
        }
        strikes.removeAll { $0.tether != nil }
        booms.append(Boom(neuron: neuron(near: held.index), start: time, strength: 1.1, seed: nextValue()))
        collapse(at: time)
    }

    private func since(_ burst: Burst, _ time: Double) -> Float {
        return Float(time - burst.start - ChatNeuralCloud.collapse)
    }

    private func squeeze(_ time: Double) -> Float {
        guard let burst, !burst.banged else {
            return 0
        }
        let part = min(1, max(0, 1 + since(burst, time) / Float(ChatNeuralCloud.collapse)))
        return part * part * part
    }

    private mutating func bang(at time: Double, size: NSSize, spot: SIMD2<Float>?) {
        burstCount += 1
        strands.removeAll(keepingCapacity: true)
        let pieces = torn
        torn.removeAll()
        strikes.removeAll()
        booms.removeAll()
        queued.removeAll()
        tension = 0
        emitDebt = 0
        kick = 1
        for index in particles.indices {
            particles[index].offset = SIMD3(0, 0, 0)
            particles[index].velocity = SIMD3(0, 0, 0)
        }
        motes.removeAll(keepingCapacity: true)
        guard size.width > 0, size.height > 0 else {
            riders.removeAll()
            return
        }
        let scale = effect(size) / 116
        let center = heart(size)
        let homes = particles.indices.map { project(rest($0, time: time), size: size, time: time).point - center }
        let homing = particles.count * ChatNeuralCloud.homingPerParticle
        for index in 0 ..< homing + ChatNeuralCloud.freeMotes {
            let angle = nextValue() * 2 * .pi
            let target: Int? = index < homing ? index % particles.count : nil
            let speed = (target == nil ? 90 + pow(nextValue(), 1.6) * 1150 : 105 + pow(nextValue(), 1.6) * 825) * 0.7 * scale
            let size = (target == nil ? 0.5 + nextValue() * 1.1 : 0.55 + nextValue() * 0.45) * scale
            let delay = ChatNeuralCloud.formDelay + (target.map { simd_length(homes[$0]) } ?? 0) / (1100 * scale) + nextValue() * 0.05
            motes.append(Mote(position: SIMD2(0, 0), velocity: SIMD2(cos(angle), sin(angle)) * speed, life: 0.5 + nextValue() * 0.75, size: size, shade: nextValue() < 0.34 ? 0.55 : 1, target: target, delay: delay))
        }
        guard let spot else {
            riders.removeAll()
            return
        }
        let reach = simd_length(spot)
        let out = reach > 1 ? spot / reach : SIMD2<Float>(1, 0)
        let hand: Float = nextValue() < 0.5 ? -1 : 1
        let around = SIMD2(-out.y, out.x) * hand
        let capture = ChatNeuralCloud.capture * scale
        let orbit = sqrt(2 * ChatNeuralCloud.well * scale * scale * scale * capture * 0.55) / max(reach, capture)
        for _ in 0 ..< ChatNeuralCloud.strandCount {
            let angle = nextValue() * 2 * .pi
            let speed = orbit * 0.75 * (0.15 + 0.85 * pow(nextValue(), 1.3))
            let target = Int(nextValue() * Float(homing)) % homing
            strands.append(Strand(start: 0.02 + 0.14 * pow(nextValue(), 1.3), launch: SIMD2(cos(angle), sin(angle)) * speed + around * (orbit * 0.22), width: (0.3 + nextValue() * 0.38) * scale, shade: nextValue() < 0.3 ? 0.55 : 1, head: 0, lead: false, target: target))
        }
        for (order, index) in pieces.enumerated().reversed() where order < riders.count {
            let lead = order == 0
            let angle = nextValue() * 2 * .pi
            let launch = lead ? out * (orbit * 0.5) + around * (orbit * 0.4) : SIMD2(cos(angle), sin(angle)) * (orbit * (0.4 + nextValue() * 0.3)) + around * (orbit * 0.22)
            strands.append(Strand(start: lead ? 0.16 : 0.04 + 0.1 * nextValue(), launch: launch, width: min(1.1 * scale, riders[order].size * 0.62), shade: 1, head: riders[order].size, lead: lead, target: index))
        }
    }

    private mutating func advanceBurst(to time: Double, size: NSSize) {
        guard var current = burst else {
            return
        }
        let age = since(current, time)
        if !current.banged, age >= 0 {
            current.banged = true
            bang(at: time, size: size, spot: cursor)
            current.strands = strands.count
        }
        if current.banged, !current.pulsed, age >= ChatNeuralCloud.revealAt {
            current.pulsed = true
            boom(Int(nextValue() * Float(neurons.count)) % neurons.count, at: time)
        }
        if age > ChatNeuralCloud.revealAt + ChatNeuralCloud.revealDuration + 0.05, strands.isEmpty, !motes.contains(where: { $0.target == nil }) {
            burst = nil
            cursor = nil
            motes.removeAll()
            riders.removeAll()
            nextStrike = time + 0.4
        } else {
            burst = current
        }
    }

    private mutating func emit(_ delta: Float, level: Float, time: Double, size: NSSize) {
        guard level > 0.01, size.width > 0, size.height > 0, sparks.count < 900 else {
            emitDebt = 0
            return
        }
        let scale = effect(size) / 116
        let center = heart(size)
        let shrink = 1 - 0.82 * max(0, level - 1)
        let wild = min(1, level)
        emitDebt += (16 * min(1, level * 5) + 420 * pow(wild, 2.2) + 900 * max(0, level - 1)) * delta
        while emitDebt >= 1 {
            emitDebt -= 1
            let index = Int(nextValue() * Float(particles.count)) % particles.count
            let from = (project(position(index, time: time), size: size, time: time).point - center) * shrink
            let length = simd_length(from)
            let turn = (nextValue() - 0.5) * 2.4
            let out = length > 0.5 ? from / length : SIMD2<Float>(1, 0)
            let heading = SIMD2(out.x * cos(turn) - out.y * sin(turn), out.x * sin(turn) + out.y * cos(turn))
            let speed = (30 + pow(nextValue(), 1.5) * 190) * (0.7 + wild * 0.9) * scale
            sparks.append(Mote(position: from, velocity: heading * speed, life: 0.22 + nextValue() * 0.45, size: (0.4 + nextValue() * 0.75) * scale, shade: nextValue() < 0.34 ? 0.55 : 1))
        }
    }

    private mutating func stepMotes(_ delta: Float, time: Double, size: NSSize) {
        let fade = exp(-2.6 * delta)
        var index = 0
        while index < sparks.count {
            sparks[index].age += delta
            if sparks[index].age > sparks[index].life {
                sparks.swapAt(index, sparks.count - 1)
                sparks.removeLast()
                continue
            }
            sparks[index].velocity *= fade
            sparks[index].position += sparks[index].velocity * delta
            index += 1
        }
        guard let burst, burst.banged, !motes.isEmpty else {
            return
        }
        guard size.width > 0, size.height > 0 else {
            motes.removeAll { $0.target == nil }
            return
        }
        let age = since(burst, time)
        let scale = effect(size) / 116
        let center = heart(size)
        let homes = particles.indices.map { project(rest($0, time: time), size: size, time: time).point - center }
        index = 0
        while index < motes.count {
            var mote = motes[index]
            let speed = simd_length(mote.velocity)
            mote.velocity *= exp(-(2.4 + speed * 0.011 / scale) * delta)
            if let target = mote.target, age > mote.delay {
                let part = min(1, (age - mote.delay) / 0.5)
                let grip = part * part * (3 - 2 * part)
                mote.velocity += ((homes[target] - mote.position) * (13 * grip) - mote.velocity) * (1 - exp(-delta * 20 * grip))
            }
            mote.position += mote.velocity * delta
            if mote.target == nil, age > mote.life {
                motes.swapAt(index, motes.count - 1)
                motes.removeLast()
                continue
            }
            motes[index] = mote
            index += 1
        }
    }

    private mutating func stepRiders(_ delta: Float, time: Double, size: NSSize) {
        guard !riders.isEmpty else {
            return
        }
        guard size.width > 0, size.height > 0, let hand = cursor else {
            riders.removeAll()
            return
        }
        let ease = squeeze(time)
        let ring = 8 * effect(size) / 116 * (1 - 0.6 * ease) * (0.45 + 0.55 * pending)
        let substeps = max(1, Int(ceil(delta / 0.012)))
        let dt = delta / Float(substeps)
        for index in riders.indices {
            var rider = riders[index]
            rider.angle += rider.turn * (1 + 2 * ease) * delta
            let slot = hand + SIMD2(cos(rider.angle), sin(rider.angle)) * (ring * rider.reach)
            let stiffness = rider.stiffness * (1 + 3 * ease)
            let damping = sqrt(stiffness) * 1.3
            for _ in 0 ..< substeps {
                rider.velocity += ((slot - rider.position) * stiffness - rider.velocity * damping) * dt
                rider.position += rider.velocity * dt
            }
            riders[index] = rider
        }
    }

    private var pending: Float {
        guard let burst, burst.banged, burst.strands > 0 else {
            return 1
        }
        return Float(strands.filter { !$0.flying }.count) / Float(burst.strands)
    }

    private mutating func stepStrands(_ delta: Float, time: Double, size: NSSize) {
        guard let burst, burst.banged, !strands.isEmpty else {
            return
        }
        guard size.width > 0, size.height > 0 else {
            strands.removeAll()
            riders.removeAll()
            return
        }
        let age = since(burst, time)
        let scale = effect(size) / 116
        let center = heart(size)
        let homes = particles.indices.map { project(rest($0, time: time), size: size, time: time).point - center }
        let well = ChatNeuralCloud.well * scale * scale * scale
        let soft = 18 * scale
        let capture = ChatNeuralCloud.capture * scale
        let substeps = max(1, Int(ceil(delta / 0.0045)))
        let dt = delta / Float(substeps)
        var index = 0
        while index < strands.count {
            var strand = strands[index]
            if !strand.flying {
                guard age >= strand.start else {
                    index += 1
                    continue
                }
                strand.flying = true
                strand.position = cursor ?? SIMD2(0, 0)
                strand.velocity = strand.launch
                strand.trail = [strand.position]
                if strand.head > 0, !riders.isEmpty {
                    riders.removeLast()
                }
            }
            let mote = strand.target < motes.count ? motes[strand.target] : nil
            let anchor = mote?.position ?? SIMD2<Float>(0, 0)
            let drift = mote?.velocity ?? SIMD2<Float>(0, 0)
            let particle = mote?.target ?? strand.target % particles.count
            for _ in 0 ..< substeps {
                let offset = strand.position - anchor
                let distance = simd_length(offset)
                let depth = max(0, 1 - distance / capture)
                if depth > 0 || strand.inside > 0 || age > 0.85 {
                    strand.inside += dt
                }
                let grip: Float = ChatNeuralCloud.ramp(strand.inside, from: 0.05, to: 0.18)
                let distSq: Float = distance * distance + soft * soft
                let pullFactor: Float = (well / pow(distSq, 1.5)) * (1 - grip) * dt
                strand.velocity -= offset * pullFactor
                let dragFactor: Float = min(Float(1), dt * (0.6 + 20 * depth))
                let relVel: SIMD2<Float> = strand.velocity - drift
                strand.velocity -= relVel * dragFactor
                if grip > 0 {
                    let toAnchor: SIMD2<Float> = anchor - strand.position
                    let targetVel: SIMD2<Float> = toAnchor * (18 * grip) + drift
                    let blend: Float = min(Float(1), dt * 24 * grip)
                    strand.velocity += (targetVel - strand.velocity) * blend
                }
                strand.position += strand.velocity * dt
                strand.trail.append(strand.position)
                if strand.trail.count > ChatNeuralCloud.strandTrail {
                    strand.trail.removeFirst()
                }
            }
            if age > 1.1 || age - strand.start > 1.6 || (strand.inside > 0.18 && simd_distance(anchor, homes[particle]) < 4 * scale) {
                bolt(to: particle, at: time)
                if strand.lead {
                    let nearest = neuron(near: particle)
                    booms.append(Boom(neuron: nearest, start: time, strength: 0.75, seed: nextValue()))
                    charge[nearest] = 1
                    kick = max(kick, 0.6)
                    landCount += 1
                }
                strands.swapAt(index, strands.count - 1)
                strands.removeLast()
                continue
            }
            strands[index] = strand
            index += 1
        }
    }

    private mutating func bolt(to particle: Int, at time: Double) {
        guard strikes.count < ChatNeuralCloud.boltLimit else {
            return
        }
        let from = Int(nextValue() * Float(neurons.count)) % neurons.count
        random = ChatNeuralCloud.hash(random)
        strikes.append(Strike(from: from, to: from, start: time, seed: random, tether: particle))
        charge[from] = 1
        kick = max(kick, 0.35)
    }

    mutating func step(to time: Double, size: NSSize = .zero) {
        let delta = lastTime.map { min(0.05, max(0, time - $0)) } ?? 0
        lastTime = time
        warp += delta * Double(3.2 * tension * tension)
        advanceBurst(to: time, size: size)
        let collapsing = burst.map { !$0.banged } ?? false
        let substeps = max(1, Int(ceil(delta / 0.008)))
        let dt = Float(delta) / Float(substeps)
        var pull: Float = 0
        let held = size.width > 0 && size.height > 0 ? grab : nil
        var follow: [Float] = []
        var goal = SIMD2<Float>(0, 0)
        if let held {
            let home = rest(held.index, time: time)
            follow = particles.indices.map { index in
                let gap = simd_distance(rest(index, time: time), home)
                return index == held.index ? 0 : exp(-gap * gap / 0.3) * 0.6
            }
            let soft = span(size) * 0.36 * ChatNeuralCloud.bandLength
            let travel = held.target - held.click
            let length = simd_length(travel)
            goal = heart(size) + held.origin
            if length > 0.01 {
                goal += travel * (soft * log(1 + length / soft) / length)
                let heading = SIMD3(travel.x, -travel.y, 0) / length
                let turned = strain + (heading - strain) * (1 - exp(-Float(delta) * 12))
                let norm = simd_length(turned)
                strain = norm > 0.05 ? turned / norm : heading
            }
            pull = self.pull(held, size: size)
        }
        let damping = 9 - 4.5 * tension
        for _ in 0 ..< substeps {
            var lead = SIMD3<Float>(0, 0, 0)
            if let held {
                let index = held.index
                let point = position(index, time: time)
                let scale = span(size) * 0.36 * pulse(time) / ChatNeuralCloud.depth(point.z)
                let seen = project(point, size: size, time: time).point
                let error = SIMD3((goal.x - seen.x) / scale, (seen.y - goal.y) / scale, 0)
                particles[index].velocity += (error * 280 - particles[index].velocity * 15) * dt
                particles[index].offset += particles[index].velocity * dt
                lead = particles[index].offset
            }
            for index in particles.indices where index != held?.index {
                let home = follow.isEmpty ? SIMD3<Float>(0, 0, 0) : lead * follow[index]
                let acceleration = (home - particles[index].offset) * 90 - particles[index].velocity * damping
                particles[index].velocity += acceleration * dt
                particles[index].offset += particles[index].velocity * dt
            }
        }
        let aim: Float = burst != nil ? (collapsing ? 1 : 0) : min(1, pull)
        tension += (aim - tension) * (1 - exp(-Float(delta) * (aim > tension ? 12 : 3.2)))
        hum += Float(delta) * 2 * .pi * (5.5 + 8.5 * tension)
        if hum > 20 * .pi {
            hum -= 20 * .pi
        }
        if tension > 0.6, delta > 0 {
            let wild = (tension - 0.6) / 0.4
            let shake = wild * wild * 22 * Float(delta)
            for index in particles.indices where index != grab?.index {
                particles[index].velocity += SIMD3(nextValue() - 0.5, nextValue() - 0.5, nextValue() - 0.5) * (2 * shake)
            }
        }
        kick = max(kick, tension * 0.85)
        if tension > 0.05, burst == nil {
            nextStrike = min(nextStrike, time + 0.06 + Double(1 - pow(tension, 0.6)) * 0.9)
        }
        if let held, burst == nil, pull >= 1 {
            tear(held, at: time, size: size)
        }
        emit(Float(delta), level: burst.map { $0.banged ? 0 : 1 + squeeze(time) } ?? tension, time: time, size: size)
        stepMotes(Float(delta), time: time, size: size)
        stepRiders(Float(delta), time: time, size: size)
        stepStrands(Float(delta), time: time, size: size)
        for boom in booms {
            let age = Float(time - boom.start)
            let front = age * ChatNeuralCloud.waveSpeed
            let fade = max(0, 1 - age / Float(ChatNeuralCloud.boomLife))
            let center = particles[neurons[boom.neuron]].base
            for index in particles.indices {
                let away = particles[index].base - center
                let distance = simd_length(away)
                let band = (distance - front) / ChatNeuralCloud.waveBand
                guard distance > 0.001, abs(band) < 2.5 else {
                    continue
                }
                let push = boom.strength * 30 * exp(-band * band) * fade * fade * Float(delta)
                particles[index].velocity += away * (push / distance)
            }
        }
        let decay = Float(exp(-delta * 2.4))
        for index in charge.indices {
            charge[index] *= decay
        }
        kick *= Float(exp(-delta * 3.6))
        for index in strikes.indices where !strikes[index].landed && time - strikes[index].start >= 0.045 {
            strikes[index].landed = true
            if strikes[index].tether == nil {
                boom(strikes[index].to, at: strikes[index].start + 0.045)
            } else {
                charge[strikes[index].from] = 1
            }
        }
        strikes.removeAll { time - $0.start >= ChatNeuralCloud.strikeLife }
        booms.removeAll { time - $0.start >= ChatNeuralCloud.boomLife }
        let ready = queued.filter { $0.at <= time }
        queued.removeAll { $0.at <= time }
        for item in ready where strikes.count < 4 && morph == nil {
            strike(from: item.neuron, at: time)
        }
        if morph == nil, !(burst?.banged ?? false), time >= nextStrike {
            let calm = quiet ? 1.5 + Double(nextValue()) * 2.3 : 0.32 + Double(nextValue()) * 0.5
            let wild = 0.03 + Double(nextValue()) * 0.05
            nextStrike = time + calm + (wild - calm) * Double(pow(tension, 0.6))
            if strikes.count < (quiet ? 1 : 3) + Int(tension * 10) {
                let from = Int(nextValue() * Float(neurons.count)) % neurons.count
                if let grab, tension > 0.2, nextValue() < 0.3 + tension * 0.4 {
                    random = ChatNeuralCloud.hash(random)
                    strikes.append(Strike(from: from, to: from, start: time, seed: random, tether: grab.index))
                    charge[from] = max(charge[from], 0.5)
                } else {
                    strike(from: from, at: time)
                }
            }
        }
    }

    var resting: Bool {
        return strikes.isEmpty && booms.isEmpty && queued.isEmpty && kick < 0.02 && morph == nil && !engaged
    }

    private func rotate(_ point: SIMD3<Float>, axis: SIMD3<Float>, angle: Float) -> SIMD3<Float> {
        let c = cos(angle), s = sin(angle)
        return point * c + simd_cross(axis, point) * s + axis * simd_dot(axis, point) * (1 - c)
    }

    private func pulse(_ time: Double) -> Float {
        return 1 + Float(sin(time * .pi * 2 / 1.4)) * 0.06 + kick * 0.08
    }

    private func rest(_ index: Int, time: Double) -> SIMD3<Float> {
        let particle = particles[index]
        let turn = Float(time + warp)
        var point = rotate(particle.base, axis: particle.axis, angle: particle.speed * turn + particle.twinkle)
        let wobble = turn * 0.9 + particle.twinkle
        point += SIMD3(sin(wobble * 1.3), cos(wobble * 1.1), sin(wobble * 0.7)) * 0.035
        let tilt = 0.35 + Float(sin(time * 0.31)) * 0.15
        return rotate(point, axis: SIMD3(1, 0, 0), angle: tilt)
    }

    private func position(_ index: Int, time: Double) -> SIMD3<Float> {
        return rest(index, time: time) + particles[index].offset
    }

    private func places(time: Double) -> [SIMD3<Float>] {
        guard tension > 0.004 else {
            return particles.indices.map { position($0, time: time) }
        }
        let amplitude = 0.012 * min(1, tension * 8) + 0.17 * pow(tension, 1.7)
        let origin = source.map { rest($0, time: time) }
        let held = grab?.index
        return particles.indices.map { index in
            let home = rest(index, time: time)
            let point = home + particles[index].offset
            if index == held {
                return point + SIMD3(-strain.y, strain.x, 0) * (amplitude * 0.3 * sin(hum * 1.3))
            }
            let gap = origin.map { simd_distance(home, $0) } ?? 0
            let phase = hum - gap * 4.5 + particles[index].twinkle * 0.25
            let length = simd_length(home)
            let radial = length > 0.05 ? home / length : SIMD3<Float>(0, 1, 0)
            let near = 0.55 + 0.45 * exp(-gap * gap / 0.8)
            let along = strain * sin(phase)
            let across = simd_cross(strain, radial) * (0.6 * tension * sin(phase * 1.7 + particles[index].twinkle))
            return point + (along + across + radial * (0.35 * sin(phase + 1.3))) * (amplitude * near)
        }
    }

    private func project(_ point: SIMD3<Float>, size: NSSize, time: Double) -> (point: SIMD2<Float>, depth: Float) {
        let radius = span(size) * 0.36 * pulse(time)
        let perspective = 1 / ChatNeuralCloud.depth(point.z)
        let center = heart(size)
        return (SIMD2(center.x + point.x * radius * perspective, center.y - point.y * radius * perspective), (point.z + 1) / 2)
    }

    private static func depth(_ z: Float) -> Float {
        return max(0.35, 1 - z * 0.25)
    }

    private static func ramp(_ value: Float, from start: Float, to end: Float) -> Float {
        let t = min(1, max(0, (value - start) / (end - start)))
        return t * t * (3 - 2 * t)
    }

    private func applyMorph(_ morph: Morph, to frame: inout ChatNeuralFrame, time: Double, size: NSSize) {
        let elapsed = max(0, Float((time - morph.start) * ChatNeuralCloud.morphPlaybackRate))
        let ignite = ChatNeuralCloud.ramp(elapsed, from: 0, to: 0.16)
        let expand = ChatNeuralCloud.ramp(elapsed, from: 0, to: 0.28)
        let afterglow = 1 - ChatNeuralCloud.ramp(elapsed, from: 0.7, to: 3.15)
        let flash = ignite * (1 - ChatNeuralCloud.ramp(elapsed, from: 0.18, to: 0.75))
        let reveal = ChatNeuralCloud.ramp(elapsed, from: 0, to: 0.28)
        let center = heart(size)
        let bounceTime = max(0, elapsed - 0.2)
        let bounceFade = 1 - ChatNeuralCloud.ramp(elapsed, from: 1.3, to: 1.65)
        let bounce = 1 + 0.26 * exp(-bounceTime * 3.4) * sin(bounceTime * 12) * bounceFade
        let radius = morph.radius * (0.12 + 0.88 * expand) * bounce
        let scatter = 1 + 0.2 * sin(expand * .pi)
        let particleFade = 1 - ChatNeuralCloud.ramp(elapsed, from: 0.12, to: 0.65)
        frame.particles = frame.particles.map { item in
            let point = center + (SIMD2(item.x, item.y) - center) * scatter
            return SIMD4(point.x, point.y, item.z * (1 + ignite * 0.8), item.w * (1 + ignite * 2.2) * particleFade)
        }
        let linkFade = 1 - ChatNeuralCloud.ramp(elapsed, from: 0, to: 0.26)
        frame.segmentInfo = frame.segmentInfo.map { SIMD4($0.x * linkFade, $0.y, $0.z, $0.w) }
        frame.rings = frame.rings.map { SIMD4($0.x, $0.y, $0.z, $0.w * linkFade) }
        for index in 0 ..< 52 {
            let seed = ChatNeuralCloud.hash(morph.seed &+ UInt64(index + 1) &* 7919)
            let phase = ChatNeuralCloud.unit(seed)
            let variation = ChatNeuralCloud.unit(ChatNeuralCloud.hash(seed))
            let angle = ChatNeuralCloud.unit(ChatNeuralCloud.hash(seed &+ 2)) * .pi * 2
            let start = index < 16 ? phase * 0.22 : 0.28 + phase * 2.25
            let age = elapsed - start
            let life = 0.55 + variation * 0.65
            guard age > 0, age < life else {
                continue
            }
            let envelope = ChatNeuralCloud.ramp(age, from: 0, to: 0.12) * (1 - ChatNeuralCloud.ramp(age, from: life * 0.4, to: life))
            let ending = 1 - ChatNeuralCloud.ramp(elapsed, from: 2.65, to: 3.2)
            let twinkle = 0.28 + 0.72 * pow(0.5 + 0.5 * sin(age * (10 + variation * 7) + phase * 12), 2)
            let drift = angle + sin(age * 1.6 + phase * 6) * 0.035
            let spread = ChatNeuralCloud.unit(ChatNeuralCloud.hash(seed &+ 3))
            let reach = morph.radius * (0.18 + (0.78 + spread * 0.34) * expand + sin(age * 2.2 + phase * 8) * 0.025)
            let point = center + SIMD2(cos(drift), sin(drift)) * reach
            let sparkleSize = morph.radius * (0.023 + variation * 0.04)
            frame.glints.append(SIMD4(point.x, point.y, sparkleSize, envelope * ending * twinkle * (0.65 + phase * 0.85)))
            frame.glintInfo.append(SIMD4(phase * .pi * 2, variation * .pi * 2, 0, 0))
        }
        frame.disk = SIMD4(center.x, center.y, radius, ChatNeuralCloud.ramp(elapsed, from: 0, to: 0.14))
        frame.mark = SIMD4(reveal, 0, radius / morph.radius, 0)
        frame.flare = SIMD4(flash, ignite * (1 - ChatNeuralCloud.ramp(elapsed, from: 0.1, to: 0.28)), afterglow * ignite, elapsed + 1)
        frame.core = SIMD4(center.x, center.y, morph.radius * (0.5 + flash * 0.95), flash * 1.7)
        frame.time = Float(time)
    }

    private func applyBurst(_ burst: Burst, to frame: inout ChatNeuralFrame, time: Double, size: NSSize) {
        let center = heart(size)
        let scale = effect(size) / 116
        let calm = SIMD2(span(size) * 0.3 * pulse(time), 0.05 + kick * 0.1 + 0.025 * Float(sin(time * .pi * 2 / 1.4)))
        let age = since(burst, time)
        guard age >= 0 else {
            let ease = squeeze(time)
            frame.core = SIMD4(center.x, center.y, calm.x * (1 - 0.6 * ease), calm.y + 0.3 + 0.9 * ease)
            return
        }
        let flash = exp(-age / 0.11)
        let reveal = ChatNeuralCloud.ramp(age, from: ChatNeuralCloud.revealAt, to: ChatNeuralCloud.revealAt + ChatNeuralCloud.revealDuration)
        let glow = (16 + pow(age / 0.3, 0.4) * 60) * 0.7 * scale
        frame.core = SIMD4(center.x, center.y, glow * (1 - reveal) + calm.x * reveal, flash * 2.4 + calm.y * reveal)
        let wave = age / 0.7
        if wave < 1 {
            let fade = pow(1 - wave, 1.6)
            frame.rings.append(SIMD4(center.x, center.y, (4 + 150 * pow(wave, 0.4)) * scale, 0.85 * fade))
            frame.ringInfo.append(SIMD4(0, 1, (0.4 + 1.5 * fade) * scale, 0))
        }
        frame.core.w += 0.16 * Float(strands.filter { $0.flying }.count) / Float(max(1, burst.strands))
    }

    private func shown(_ time: Double) -> Float {
        guard let burst else {
            return 1
        }
        guard burst.banged else {
            return 1 + 1.2 * squeeze(time)
        }
        return ChatNeuralCloud.ramp(since(burst, time), from: ChatNeuralCloud.revealAt, to: ChatNeuralCloud.revealAt + ChatNeuralCloud.revealDuration)
    }

    private func sprite(at point: SIMD2<Float>, velocity: SIMD2<Float>, size: Float, alpha: Float, streak: Float, limit: Float, to frame: inout ChatNeuralFrame) {
        guard alpha > 0.01 else {
            return
        }
        let speed = simd_length(velocity)
        let heading = speed > 0.01 ? velocity / speed : SIMD2<Float>(1, 0)
        frame.sprites.append(SIMD4(point.x, point.y, size, alpha))
        frame.sprites.append(SIMD4(heading.x, heading.y, min(limit, 1 + speed / streak), 0))
    }

    private func halo(at point: SIMD2<Float>, radius: Float, alpha: Float, to frame: inout ChatNeuralFrame) {
        guard alpha > 0.01, radius > 0.1 else {
            return
        }
        frame.sprites.append(SIMD4(point.x, point.y, radius, alpha))
        frame.sprites.append(SIMD4(1, 0, 1, 1))
    }

    private func line(from start: SIMD2<Float>, to end: SIMD2<Float>, width: Float, alpha: Float, to frame: inout ChatNeuralFrame) {
        let way = end - start
        let length = simd_length(way)
        guard alpha > 0.01, width > 0.01, length > 0.05 else {
            return
        }
        let middle = (start + end) / 2
        frame.sprites.append(SIMD4(middle.x, middle.y, width, alpha))
        frame.sprites.append(SIMD4(way.x / length, way.y / length, (length / 2 + width) / width, 2))
    }

    func frame(time: Double, size: NSSize) -> ChatNeuralFrame {
        var frame = ChatNeuralFrame()
        let unit = sqrt(span(size) / 20)
        let breath = 0.8 + 0.2 * Float(sin(time * .pi * 2 / 1.4) + 1) / 2 + kick * 0.25
        let middle = heart(size)
        let ease = squeeze(time)
        let shrink = 1 - 0.82 * ease
        let seen = shown(time)
        let gone = Set(torn)
        let projected = places(time: time).map { spot -> (point: SIMD2<Float>, depth: Float) in
            let item = project(spot, size: size, time: time)
            return (middle + (item.point - middle) * shrink, item.depth)
        }
        let neuronSet = Set(neurons)
        let waves = booms.map { boom -> (center: SIMD3<Float>, front: Float, power: Float) in
            let age = Float(time - boom.start)
            let fade = max(0, 1 - age / Float(ChatNeuralCloud.boomLife))
            return (particles[neurons[boom.neuron]].base, age * ChatNeuralCloud.waveSpeed, boom.strength * pow(fade, 1.5))
        }
        for index in particles.indices where !neuronSet.contains(index) && !gone.contains(index) {
            let item = projected[index]
            let particle = particles[index]
            let twinkle = 0.7 + 0.3 * sin(Float(time) * 3.3 + particle.twinkle * 3)
            var wave: Float = 0
            for item in waves {
                let band = (simd_distance(particle.base, item.center) - item.front) / (ChatNeuralCloud.waveBand * 0.8)
                wave += exp(-band * band) * item.power
            }
            wave = min(1.2, wave)
            let brightness = min(1.6, (0.2 + item.depth * 0.55) * twinkle * breath + wave * 1.1) * seen
            guard brightness > 0.004 else {
                continue
            }
            frame.particles.append(SIMD4(item.point.x, item.point.y, (0.15 + item.depth * 0.17) * particle.size * unit * (1 + wave * 0.45), brightness))
        }
        for (slot, index) in neurons.enumerated() where !gone.contains(index) {
            let item = projected[index]
            let level = charge[slot]
            let brightness = min(1.8, (0.45 + item.depth * 0.45) * breath + level * 1.2) * seen
            guard brightness > 0.004 else {
                continue
            }
            frame.particles.append(SIMD4(item.point.x, item.point.y, (0.3 + item.depth * 0.2 + level * 0.3) * unit, brightness))
        }
        if let grab, burst == nil {
            let held = projected[grab.index].point
            let anchor = project(rest(grab.index, time: time), size: size, time: time).point
            frame.particles.append(SIMD4(held.x, held.y, (0.6 + tension * 0.6) * unit, 1 + tension * 0.9))
            let direction = held - anchor
            let length = simd_length(direction)
            if length > 2 {
                let normal = SIMD2(-direction.y, direction.x) / length
                let pieces = 9
                var previous = anchor
                let info = SIMD4<Float>(0.2 + tension * 0.5, 0.11 * unit, 0.5 * unit, 0)
                for index in 1 ... pieces {
                    let along = Float(index) / Float(pieces)
                    let sway = sin(along * .pi) * sin(hum * 2 + along * 5) * tension * unit * 2.2
                    let point = anchor + direction * along + normal * sway
                    frame.segments.append(SIMD4(previous.x, previous.y, point.x, point.y))
                    frame.segmentInfo.append(info)
                    previous = point
                }
            }
        }
        for boom in booms {
            let age = Float((time - boom.start) / ChatNeuralCloud.boomLife)
            let center = projected[neurons[boom.neuron]].point
            let front = Float(time - boom.start) * ChatNeuralCloud.waveSpeed * span(size) * 0.36 * pulse(time)
            frame.rings.append(SIMD4(center.x, center.y, max(0.5, front), (1 - age) * (1 - age) * 0.38 * boom.strength))
            frame.ringInfo.append(SIMD4(boom.seed, 0, 0, 0))
            if age < 0.22 {
                frame.particles.append(SIMD4(center.x, center.y, (0.45 + age * 2.2) * unit, (0.22 - age) * 5))
            }
        }
        for strike in strikes {
            let age = time - strike.start
            let flicker: Float = Int(age * 40) % 3 == 1 ? 0.4 : 1
            let intensity = (age < 0.03 ? Float(age / 0.03) : Float(exp(-age / ChatNeuralCloud.strikeLife * 3.2))) * flicker
            guard intensity > 0.02 else {
                continue
            }
            let from = projected[neurons[strike.from]].point, to = projected[strike.tether ?? neurons[strike.to]].point
            let direction = to - from
            let length = max(0.001, simd_length(direction))
            let normal = SIMD2(-direction.y, direction.x) / length
            let shape = ChatNeuralCloud.hash(strike.seed &+ UInt64(age * 22))
            var path: [SIMD2<Float>] = [from]
            let segments = 6
            for index in 1 ..< segments {
                let jitter = ChatNeuralCloud.unit(ChatNeuralCloud.hash(shape &+ UInt64(index))) - 0.5
                let along = Float(index) / Float(segments)
                let envelope = sin(along * .pi)
                path.append(from + direction * along + normal * jitter * length * 0.38 * envelope)
            }
            path.append(to)
            let info = SIMD4<Float>(intensity, 0.2 * unit, 0.85 * unit, 0)
            for index in 0 ..< path.count - 1 {
                frame.segments.append(SIMD4(path[index].x, path[index].y, path[index + 1].x, path[index + 1].y))
                frame.segmentInfo.append(info)
            }
            let forkSeed = ChatNeuralCloud.hash(strike.seed &+ 99)
            if ChatNeuralCloud.unit(forkSeed) < 0.6 {
                let origin = path[1 + Int(ChatNeuralCloud.unit(ChatNeuralCloud.hash(forkSeed)) * Float(segments - 2))]
                let side: Float = ChatNeuralCloud.unit(ChatNeuralCloud.hash(forkSeed &+ 1)) < 0.5 ? -1 : 1
                let bend = ChatNeuralCloud.unit(ChatNeuralCloud.hash(shape &+ 77)) - 0.5
                let middle = origin + direction * 0.18 + normal * side * length * (0.16 + bend * 0.1)
                let end = middle + direction * 0.14 + normal * side * length * 0.1
                let forkInfo = SIMD4<Float>(intensity * 0.7, 0.15 * unit, 0.65 * unit, 0)
                frame.segments.append(SIMD4(origin.x, origin.y, middle.x, middle.y))
                frame.segmentInfo.append(forkInfo)
                frame.segments.append(SIMD4(middle.x, middle.y, end.x, end.y))
                frame.segmentInfo.append(forkInfo)
            }
        }
        if let morph {
            applyMorph(morph, to: &frame, time: time, size: size)
            return frame
        }
        let scale = effect(size) / 116
        frame.bound = side.map { max($0, reach ?? $0) * 1.7 } ?? 0
        for spark in sparks {
            let part = spark.age / spark.life
            sprite(at: middle + spark.position, velocity: spark.velocity, size: spark.size, alpha: (1 - part) * min(1, part * 8) * spark.shade, streak: 120 * scale, limit: 3, to: &frame)
        }
        if let cursor, let burst, !riders.isEmpty || !strands.isEmpty {
            let left = pending
            let age = since(burst, time)
            if burst.banged {
                halo(at: middle + cursor, radius: (5 + 9 * left) * scale, alpha: 0.5 * left + 0.5 * exp(-age / 0.18), to: &frame)
            } else {
                halo(at: middle + cursor, radius: 13 * scale * (1 - 0.35 * ease), alpha: 0.12 + 0.5 * ease, to: &frame)
            }
        }
        for rider in riders {
            sprite(at: middle + rider.position, velocity: rider.velocity, size: rider.size, alpha: 1 + 0.8 * ease, streak: 150 * scale, limit: 2.8, to: &frame)
        }
        if let burst {
            let age = since(burst, time)
            for mote in motes {
                let part = age / mote.life
                sprite(at: middle + mote.position, velocity: mote.velocity, size: mote.size, alpha: (mote.target == nil ? max(0, 1 - part * part) : 1 - seen) * mote.shade, streak: 220 * scale, limit: 3.2, to: &frame)
            }
            for strand in strands where strand.flying {
                let fade = min(1, (age - strand.start) / 0.04) * (1 - 0.7 * ChatNeuralCloud.ramp(strand.inside, from: 0.05, to: 0.3))
                if strand.head > 0 {
                    sprite(at: middle + strand.position, velocity: SIMD2(0, 0), size: strand.head * (1 - 0.4 * min(1, strand.inside / 0.3)), alpha: fade, streak: 1, limit: 1, to: &frame)
                }
                let last = strand.trail.count - 1
                var slot = last
                while slot >= 2 {
                    let thin = 1 - Float(last - slot) / Float(ChatNeuralCloud.strandTrail - 1)
                    line(from: middle + strand.trail[slot], to: middle + strand.trail[slot - 2], width: strand.width * (0.4 + 0.6 * thin), alpha: fade * strand.shade * pow(thin, 1.4), to: &frame)
                    slot -= 2
                }
            }
            applyBurst(burst, to: &frame, time: time, size: size)
            return frame
        }
        let center = heart(size)
        frame.core = SIMD4(center.x, center.y, span(size) * 0.3 * pulse(time), 0.05 + kick * 0.1 + 0.025 * Float(sin(time * .pi * 2 / 1.4)) + tension * tension * 0.22)
        return frame
    }
}

private final class ChatNeuralDriver {
    static let queue = DispatchQueue(label: "chat.neural.render", qos: .userInteractive)

    private let lock = NSLock()
    private var cloud = ChatNeuralCloud(seed: UInt64.random(in: 1 ... UInt64.max))
    private let started = CACurrentMediaTime() - Double.random(in: 0 ... 10)
    private var timer: DispatchSourceTimer?
    private var color: NSColor = .labelColor
    private var space: CGColorSpace?
    private var tint: ChatNeuralTint?
    private var size: NSSize = .zero
    private var scale: CGFloat = 2
    private var mask: ChatNeuralMask?
    private var skips = false
    private var holds = 0
    private var engaged = false
    private var bursts = 0
    private var tears = 0
    private var landings = 0
    private var generation = 0
    private var pending: (output: ChatNeuralRasterOutput, built: Int)?
    private var delivering = false
    private let raster = ChatNeuralRaster()
    var show: ((ChatNeuralRasterOutput) -> Void)?
    var settled: (() -> Void)?
    var burst: (() -> Void)?
    var tore: (() -> Void)?
    var landed: (() -> Void)?

    var now: Double {
        return CACurrentMediaTime() - started
    }

    func setSide(_ value: CGFloat?) {
        lock.lock()
        cloud.side = value.flatMap { $0 > 0 ? Float($0) : nil }
        lock.unlock()
    }

    func setReach(_ value: CGFloat?) {
        lock.lock()
        cloud.reach = value.flatMap { $0 > 0 ? Float($0) : nil }
        lock.unlock()
    }

    func setAnchor(_ value: CGPoint?) {
        lock.lock()
        cloud.anchor = value.map { SIMD2(Float($0.x), Float($0.y)) }
        generation += 1
        holds = 2
        lock.unlock()
    }

    func flush() -> ChatNeuralRasterOutput? {
        var output: ChatNeuralRasterOutput?
        ChatNeuralDriver.queue.sync {
            output = draw(step: false, synced: true)
        }
        return output
    }

    func calm() {
        lock.lock()
        cloud.calm()
        engaged = false
        lock.unlock()
    }

    func grab(at point: CGPoint) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let grabbed = cloud.grab(at: SIMD2(Float(point.x), Float(point.y)), time: now, size: size)
        if grabbed {
            engaged = true
        }
        return grabbed
    }

    func drag(to point: CGPoint) -> Float? {
        lock.lock()
        defer { lock.unlock() }
        return cloud.drag(to: SIMD2(Float(point.x), Float(point.y)), size: size)
    }

    func release() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        cloud.release(at: now)
        engaged = cloud.engaged
        return engaged
    }

    func configure(color: NSColor? = nil, space: CGColorSpace? = nil, size: NSSize? = nil, scale: CGFloat? = nil) {
        lock.lock()
        if let color {
            self.color = color
            tint = nil
        }
        if let space, space != self.space {
            self.space = space
            tint = nil
        }
        if let size, size != self.size {
            self.size = size
            generation += 1
        }
        if let scale, scale != self.scale {
            self.scale = scale
            generation += 1
        }
        lock.unlock()
    }

    func setQuiet(_ value: Bool) {
        lock.lock()
        cloud.quiet = value
        lock.unlock()
    }

    func excite() {
        lock.lock()
        cloud.excite(at: now)
        lock.unlock()
    }

    func beginMorph(radius: Float, mask: ChatNeuralMask?) {
        lock.lock()
        self.mask = mask
        cloud.beginMorph(at: now, radius: radius)
        lock.unlock()
    }

    func start() {
        guard timer == nil else {
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: ChatNeuralDriver.queue)
        timer.schedule(deadline: .now(), repeating: 1.0 / 60, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            self?.draw(step: true)
        }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    func redraw() {
        ChatNeuralDriver.queue.async { [weak self] in
            self?.draw(step: false)
        }
    }

    @discardableResult
    private func draw(step: Bool, synced: Bool = false) -> ChatNeuralRasterOutput? {
        lock.lock()
        let time = now
        if synced {
            holds = 2
        }
        if step {
            cloud.step(to: time, size: size)
            if cloud.tears != tears {
                tears = cloud.tears
                if let tore {
                    DispatchQueue.main.async(execute: tore)
                }
            }
            if cloud.bursts != bursts {
                bursts = cloud.bursts
                if let burst {
                    DispatchQueue.main.async(execute: burst)
                }
            }
            if cloud.landings != landings {
                landings = cloud.landings
                if let landed {
                    DispatchQueue.main.async(execute: landed)
                }
            }
            if engaged, !cloud.engaged {
                engaged = false
                if let settled {
                    DispatchQueue.main.async(execute: settled)
                }
            }
            if holds > 0 {
                holds -= 1
                lock.unlock()
                return nil
            }
            if cloud.quiet, cloud.resting {
                skips.toggle()
                if skips {
                    lock.unlock()
                    return nil
                }
            }
        }
        let size = self.size
        let built = generation
        let frame = cloud.frame(time: time, size: size)
        let tint = self.tint ?? ChatNeuralTint(color, space: space)
        self.tint = tint
        let scale = self.scale, mask = self.mask
        lock.unlock()
        guard size.width > 0, size.height > 0 else {
            return nil
        }
        let output = raster.render(frame, tint: tint, size: size, scale: scale, mask: mask)
        if synced {
            return output
        }
        deliver(output, built: built)
        return nil
    }

    private func deliver(_ output: ChatNeuralRasterOutput, built: Int) {
        lock.lock()
        pending = (output, built)
        let schedule = !delivering
        delivering = true
        lock.unlock()
        if schedule {
            DispatchQueue.main.async { [weak self] in
                self?.apply()
            }
        }
    }

    private func apply() {
        lock.lock()
        let item = pending
        pending = nil
        delivering = false
        let current = generation
        let show = self.show
        lock.unlock()
        guard let item, item.built == current else {
            return
        }
        show?(item.output)
    }

    deinit {
        timer?.cancel()
    }
}

public final class ChatNeuralActivityView: NSView, CALayerDelegate {
    public var color: NSColor = .labelColor {
        didSet {
            driver.configure(color: color)
            driver.redraw()
        }
    }

    public var isQuiet: Bool = false {
        didSet {
            driver.setQuiet(isQuiet)
        }
    }

    public func excite() {
        driver.excite()
    }

    public var isInteractive = false {
        didSet {
            window?.invalidateCursorRects(for: self)
        }
    }

    public var cloudSide: CGFloat? {
        didSet {
            driver.setSide(cloudSide)
        }
    }

    public var effectSide: CGFloat? {
        didSet {
            driver.setReach(effectSide)
        }
    }

    public private(set) var cloudCenter: CGPoint?

    public func stretch(to frame: NSRect, cloudCenter center: CGPoint?) {
        guard self.frame != frame || cloudCenter != center else {
            return
        }
        cloudCenter = center
        driver.setAnchor(center)
        self.frame = frame
        window?.invalidateCursorRects(for: self)
        if window != nil, !isHidden, let output = driver.flush() {
            show(output)
        }
    }

    public var interactionChanged: ((Bool) -> Void)?
    public var burst: (() -> Void)?
    public private(set) var reached: NSPoint?

    private var dragging = false
    private var interacting = false
    private var movedAt: CFTimeInterval = 0
    private var tappedAt: CFTimeInterval = 0
    private var pull: Float = 0
    private var notch = 0
    private var buttonWatch: Timer?
    private let driver = ChatNeuralDriver()
    private let canvas = CALayer()
    private var shown: NSRect?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        driver.configure(size: frameRect.size)
        driver.show = { [weak self] output in
            self?.show(output)
        }
        driver.settled = { [weak self] in
            self?.settle()
        }
        driver.tore = { [weak self] in
            guard let self, self.window != nil else {
                return
            }
            self.pull = 0
            self.notch = 0
            self.tap(.levelChange)
        }
        driver.burst = { [weak self] in
            guard let self, self.window != nil else {
                return
            }
            self.pull = 0
            self.notch = 0
            self.tap(.levelChange)
            self.burst?()
        }
        driver.landed = { [weak self] in
            guard let self, self.window != nil else {
                return
            }
            self.tap(.alignment)
        }
        wantsLayer = true
        canvas.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "contentsScale": NSNull(), "hidden": NSNull()]
        canvas.contentsGravity = .resize
        layer?.addSublayer(canvas)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var wantsUpdateLayer: Bool {
        return true
    }

    public override func updateLayer() {
    }

    public override var isFlipped: Bool {
        return true
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateScale()
        updateTimer()
        if window == nil {
            drop()
            if interacting {
                driver.calm()
            }
            settle()
        }
    }

    private func show(_ output: ChatNeuralRasterOutput) {
        canvas.contents = output.image
        shown = output.image == nil ? nil : output.rect
        place()
    }

    private func place() {
        guard let rect = shown, let layer else {
            return
        }
        let y = layer.contentsAreFlipped() ? rect.minY : layer.bounds.height - rect.maxY
        canvas.frame = NSRect(x: rect.minX, y: y, width: rect.width, height: rect.height)
    }

    private func settle() {
        guard interacting, !dragging else {
            return
        }
        interacting = false
        interactionChanged?(false)
    }

    private var grip: NSRect {
        guard let cloudSide, cloudSide > 0 else {
            return bounds
        }
        let center = cloudCenter ?? CGPoint(x: bounds.midX, y: bounds.midY)
        return NSRect(x: center.x - cloudSide / 2, y: center.y - cloudSide / 2, width: cloudSide, height: cloudSide)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        guard view === self, isInteractive, let superview else {
            return view
        }
        return grip.contains(convert(point, from: superview)) ? view : nil
    }

    public override var mouseDownCanMoveWindow: Bool {
        return isInteractive ? false : super.mouseDownCanMoveWindow
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return isInteractive ? true : super.acceptsFirstMouse(for: event)
    }

    private func tap(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        tappedAt = CACurrentMediaTime()
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    private static func notch(_ pull: Float) -> Int {
        return Int(pow(min(1, max(0, pull)), 1.6) * 14)
    }

    private func watch() {
        let now = CACurrentMediaTime()
        if now - movedAt > 0.4, NSEvent.pressedMouseButtons & 1 == 0 {
            drop()
            return
        }
        guard pull > 0.45, pull < 1 else {
            return
        }
        let beat = 0.42 - 0.34 * Double((pull - 0.45) / 0.55)
        if now - tappedAt >= beat {
            tap(.generic)
        }
    }

    public override func resetCursorRects() {
        super.resetCursorRects()
        if isInteractive {
            addCursorRect(grip, cursor: .openHand)
        }
    }

    public override func mouseDown(with event: NSEvent) {
        guard isInteractive, !dragging, driver.grab(at: convert(event.locationInWindow, from: nil)) else {
            super.mouseDown(with: event)
            return
        }
        dragging = true
        movedAt = CACurrentMediaTime()
        reached = event.locationInWindow
        pull = 0
        notch = 0
        let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            self?.watch()
        }
        RunLoop.main.add(timer, forMode: .common)
        buttonWatch = timer
        NSCursor.closedHand.push()
        tap(.alignment)
        if !interacting {
            interacting = true
            interactionChanged?(true)
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard dragging else {
            super.mouseDragged(with: event)
            return
        }
        movedAt = CACurrentMediaTime()
        reached = event.locationInWindow
        guard let pull = driver.drag(to: convert(event.locationInWindow, from: nil)) else {
            return
        }
        self.pull = pull
        let level = ChatNeuralActivityView.notch(pull)
        if level != notch {
            notch = level
            if movedAt - tappedAt > 0.03 {
                tap(.alignment)
            }
        }
    }

    public override func mouseUp(with event: NSEvent) {
        guard dragging else {
            super.mouseUp(with: event)
            return
        }
        drop()
    }

    private func drop() {
        guard dragging else {
            return
        }
        dragging = false
        buttonWatch?.invalidate()
        buttonWatch = nil
        NSCursor.pop()
        if pull > 0.15, pull < 1 {
            tap(.generic)
        }
        pull = 0
        notch = 0
        if !driver.release() {
            settle()
        }
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateScale()
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let old = bounds.size
        super.setFrameSize(newSize)
        updateScale()
        guard var rect = shown, old != newSize else {
            return
        }
        if let cloudSide, cloudSide > 0 {
            rect = rect.offsetBy(dx: (newSize.width - old.width) / 2, dy: (newSize.height - old.height) / 2)
        } else if rect.origin == .zero, rect.size == old {
            rect = NSRect(origin: .zero, size: newSize)
        }
        shown = rect
        place()
    }

    public override func viewDidHide() {
        super.viewDidHide()
        updateTimer()
        drop()
        if interacting {
            driver.calm()
        }
        settle()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        updateTimer()
    }

    private var backingScale: CGFloat {
        return window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    public func morph(radius: CGFloat, mark: CGImage, markSize: NSSize, completion: @escaping () -> Void) {
        let badge = radius * 2
        let badgeOrigin = NSPoint(x: (bounds.width - badge) / 2, y: (bounds.height - badge) / 2)
        let rect = NSRect(x: badgeOrigin.x + round((badge - markSize.width) / 2), y: badgeOrigin.y + round((badge - markSize.height) / 2), width: markSize.width, height: markSize.height)
        let mask = ChatNeuralMask(mark, rect: rect, pixelSize: CGSize(width: bounds.width * backingScale, height: bounds.height * backingScale), scale: backingScale)
        driver.beginMorph(radius: Float(radius), mask: mask)
        DispatchQueue.main.asyncAfter(deadline: .now() + ChatNeuralCloud.morphDuration, execute: completion)
    }

    private func updateScale() {
        let scale = backingScale
        driver.configure(space: window?.colorSpace?.cgColorSpace, size: bounds.size, scale: scale)
        canvas.contentsScale = scale
    }

    private lazy var windowWatch = ChatNeuralWindowWatch { [weak self] in
        self?.updateTimer()
    }

    private func updateTimer() {
        windowWatch.watch(window)
        if ChatNeuralWindowWatch.isVisible(window) && !isHiddenOrHasHiddenAncestor {
            driver.start()
        } else {
            driver.stop()
        }
    }

    deinit {
        buttonWatch?.invalidate()
        driver.stop()
    }
}
