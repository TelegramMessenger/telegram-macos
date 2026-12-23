import Foundation
import LoomGeometry

package enum QrStudioCurve {
    package static func smooth(_ x: Double) -> Double { x * x * (3.0 - 2.0 * x) }

    package static func backOut(_ x: Double) -> Double {
        let c1 = 1.70158, c3 = c1 + 1.0, u = x - 1.0
        return 1.0 + c3 * u * u * u + c1 * u * u
    }

    package static func clamp01(_ x: Double) -> Double { min(1.0, max(0.0, x)) }
}

package func qrStudioFract(_ x: Double) -> Double { x - floor(x) }

package final class QrStudioPan {
    package static let glide: Double = 0.35
    private static let velocityLimit: CGFloat = 2600.0
    private static let settleDuration: Double = 1.6

    private var base = CGSize.zero
    private var translation = CGSize.zero
    private var velocity = CGSize.zero
    private var releaseStretch = CGSize.zero
    private var stretchBase = CGSize.zero
    private var releasedAt: Double = -10.0
    package private(set) var isDragging = false

    package init() {}

    package func begin(at t: Double) {
        guard !self.isDragging else { return }
        self.base = self.offset(at: t)
        self.stretchBase = self.stretch(at: t)
        self.velocity = .zero
        self.translation = .zero
        self.isDragging = true
    }

    package func update(translation: CGSize) {
        if self.isDragging { self.translation = translation }
    }

    package func end(translation: CGSize, velocity: CGSize, at t: Double) {
        guard self.isDragging else { return }
        self.base = CGSize(width: self.base.width + translation.width, height: self.base.height + translation.height)
        self.releaseStretch = CGSize(width: self.stretchBase.width + translation.width, height: self.stretchBase.height + translation.height)
        self.translation = .zero
        self.isDragging = false
        let limit = Self.velocityLimit
        self.velocity = CGSize(width: min(max(velocity.width, -limit), limit), height: min(max(velocity.height, -limit), limit))
        self.releasedAt = t
    }

    package func offset(at t: Double) -> CGSize {
        if self.isDragging {
            return CGSize(width: self.base.width + self.translation.width, height: self.base.height + self.translation.height)
        }
        let k = CGFloat(Self.glide * (1.0 - exp(-max(0.0, t - self.releasedAt) / Self.glide)))
        return CGSize(width: self.base.width + self.velocity.width * k, height: self.base.height + self.velocity.height * k)
    }

    package func stretch(at t: Double) -> CGSize {
        if self.isDragging {
            return CGSize(width: self.stretchBase.width + self.translation.width, height: self.stretchBase.height + self.translation.height)
        }
        let dt = max(0.0, t - self.releasedAt)
        let k = CGFloat(exp(-dt / 0.22) * cos(dt * 2.0 * .pi / 0.85))
        return CGSize(width: self.releaseStretch.width * k, height: self.releaseStretch.height * k)
    }

    package func isActive(at t: Double) -> Bool {
        self.isDragging || t - self.releasedAt < Self.settleDuration
    }
}

package struct QrStudioEdgeSqueeze {
    package var size: CGSize
    package var band: CGFloat = 90.0
    package init(size: CGSize) { self.size = size }
    package var margin: CGFloat { self.band * 1.3 }

    package func apply(_ p: CGPoint) -> (point: CGPoint, scale: CGFloat) {
        let (x, sx) = self.axis(p.x, self.size.width)
        let (y, sy) = self.axis(p.y, self.size.height)
        return (CGPoint(x: x, y: y), min(sx, sy))
    }

    package func alpha(_ scale: CGFloat) -> Double {
        QrStudioCurve.smooth(QrStudioCurve.clamp01(Double((scale - 0.08) / 0.17)))
    }

    private func axis(_ v: CGFloat, _ length: CGFloat) -> (CGFloat, CGFloat) {
        if v < self.band, v <= length - v {
            let g = exp(v / self.band - 1.0)
            return (self.band * g, g)
        }
        let w = length - v
        if w < self.band {
            let g = exp(w / self.band - 1.0)
            return (length - self.band * g, g)
        }
        return (v, 1.0)
    }
}

package enum QrStudioReveal {
    package static let frontSpeed: Double = 620.0

    package static func entrance(_ p: CGPoint, center: CGPoint, since: Double) -> Double {
        let local = (since - Double(hypot(p.x - center.x, p.y - center.y)) / self.frontSpeed) / 0.45
        return local >= 1.0 ? 1.0 : (local <= 0.0 ? 0.0 : QrStudioCurve.backOut(local))
    }

    package static func flash(_ p: CGPoint, center: CGPoint, since: Double) -> Double {
        let u = (since - Double(hypot(p.x - center.x, p.y - center.y)) / self.frontSpeed - 0.18) / 0.14
        return exp(-u * u)
    }
}

package final class QrStudioDrift {
    package struct Sample {
        package var t: Double
        package var w: SIMD2<Double>
        package var flow: SIMD2<Double>
    }

    private static let flowGain: Double = 120.0

    private var samples: [Sample] = []
    private var pathTime: Double = 0.0
    private var pathPoint = SIMD2<Double>(0.0, 0.0)
    private var flowTime: Double?
    private var flowPoint = SIMD2<Double>(0.0, 0.0)

    package init() {}

    package static func heading(_ t: Double) -> Double {
        1.2 * sin(0.025 * t) + 0.6 * sin(0.016 * t + 1.0)
    }

    package func path(at target: Double) -> SIMD2<Double> {
        var remaining = target - self.pathTime
        if abs(remaining) > 600.0 {
            self.pathTime = target
            return self.pathPoint
        }
        while abs(remaining) > 1e-9 {
            let dt = remaining > 0.0 ? min(remaining, 1.0 / 60.0) : max(remaining, -1.0 / 60.0)
            let mid = Self.heading(self.pathTime + dt / 2.0)
            self.pathPoint += SIMD2(cos(mid), sin(mid)) * dt
            self.pathTime += dt
            remaining -= dt
        }
        return self.pathPoint
    }

    package func flow(at target: Double, tilt: SIMD2<Double>) -> SIMD2<Double> {
        defer { self.flowTime = max(self.flowTime ?? target, target) }
        guard let last = self.flowTime, target > last, target - last < 0.5 else { return self.flowPoint }
        self.flowPoint += SIMD2(tilt.x, -tilt.y) * Self.flowGain * (target - last)
        return self.flowPoint
    }

    package func record(_ t: Double, _ w: SIMD2<Double>, _ flow: SIMD2<Double>) {
        if let last = self.samples.last, t <= last.t { return }
        self.samples.append(Sample(t: t, w: w, flow: flow))
        if let first = self.samples.first, t - first.t > 0.6 {
            self.samples.removeFirst(min(self.samples.count - 1, 8))
        }
    }

    package func sample(at t: Double) -> Sample {
        guard let last = self.samples.last else { return Sample(t: t, w: .zero, flow: .zero) }
        if t >= last.t { return last }
        if t <= self.samples[0].t { return self.samples[0] }
        var lo = 0, hi = self.samples.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if self.samples[mid].t <= t { lo = mid } else { hi = mid - 1 }
        }
        let a = self.samples[lo], b = self.samples[min(lo + 1, self.samples.count - 1)]
        let k = b.t > a.t ? (t - a.t) / (b.t - a.t) : 0.0
        return Sample(t: t, w: a.w + (b.w - a.w) * k, flow: a.flow + (b.flow - a.flow) * k)
    }
}

package struct QrStudioLattice {
    package struct Cell {
        package var r: Int
        package var c: Int
        package var point: CGPoint
        package var hash: Double
        package var key: Int64 { (Int64(self.r) << 32) | Int64(UInt32(truncatingIfNeeded: self.c)) }
    }

    package var dx: CGFloat
    package var dy: CGFloat
    package var velocity: SIMD2<Double>
    package var lag: ClosedRange<Double>
    package var orbit: ClosedRange<CGFloat>

    package init(dx: CGFloat, dy: CGFloat, velocity: SIMD2<Double>, lag: ClosedRange<Double>, orbit: ClosedRange<CGFloat>) {
        (self.dx, self.dy, self.velocity, self.lag, self.orbit) = (dx, dy, velocity, lag, orbit)
    }

    private func shift(_ w: SIMD2<Double>, _ flow: SIMD2<Double>, _ pan: CGSize) -> CGPoint {
        let speed = hypot(self.velocity.x, self.velocity.y)
        let angle = atan2(self.velocity.y, self.velocity.x)
        return CGPoint(
            x: CGFloat(speed * (w.x * cos(angle) - w.y * sin(angle)) + flow.x) + pan.width,
            y: CGFloat(speed * (w.x * sin(angle) + w.y * cos(angle)) + flow.y) + pan.height
        )
    }

    package func cells(in size: CGSize, at t: Double, offset: CGSize, margin: CGFloat, drift: QrStudioDrift, tilt: SIMD2<Double>) -> [Cell] {
        let w = drift.path(at: t), flow = drift.flow(at: t, tilt: tilt)
        drift.record(t, w, flow)
        let now = self.shift(w, flow, offset)
        let ox = now.x, oy = now.y
        let lags = (0 ..< 8).map { i -> CGPoint in
            let past = drift.sample(at: t - (self.lag.lowerBound + (self.lag.upperBound - self.lag.lowerBound) * Double(i) / 7.0))
            return self.shift(past.w, past.flow, offset)
        }
        let orbitRange = self.orbit.upperBound - self.orbit.lowerBound
        let r0 = Int(floor((-margin - oy) / self.dy)), r1 = Int(ceil((size.height + margin - oy) / self.dy))
        guard r0 <= r1 else { return [] }
        var cells: [Cell] = []
        for r in r0 ... r1 {
            let rowShift: CGFloat = r.isMultiple(of: 2) ? 0.0 : self.dx / 2.0
            let c0 = Int(floor((-margin - ox - rowShift) / self.dx)), c1 = Int(ceil((size.width + margin - ox - rowShift) / self.dx))
            guard c0 <= c1 else { continue }
            for c in c0 ... c1 {
                let h = Self.hash(r, c)
                let then = lags[min(Int(qrStudioFract(h * 29.3) * 8.0), 7)]
                let radius = self.orbit.lowerBound + orbitRange * CGFloat(qrStudioFract(h * 31.7))
                let period = 9.0 + 11.0 * qrStudioFract(h * 37.1)
                let a = (qrStudioFract(h * 43.3) < 0.5 ? -1.0 : 1.0) * 2.0 * .pi * t / period + h * 6.283
                cells.append(Cell(r: r, c: c, point: CGPoint(x: CGFloat(c) * self.dx + rowShift + then.x + radius * CGFloat(cos(a)), y: CGFloat(r) * self.dy + then.y + radius * CGFloat(sin(a))), hash: h))
            }
        }
        return cells
    }

    package static func hash(_ r: Int, _ c: Int) -> Double {
        var h = UInt64(bitPattern: Int64(r)) &* 0x9E37_79B9_7F4A_7C15 ^ UInt64(bitPattern: Int64(c)) &* 0xC2B2_AE3D_27D4_EB4F
        h ^= h >> 31; h &*= 0xBF58_476D_1CE4_E5B9
        h ^= h >> 27; h &*= 0x94D0_49BB_1331_11EB
        h ^= h >> 31
        return Double(h >> 11) / Double(UInt64(1) << 53)
    }
}

package enum QrStudioMesh {
    package static func points(at time: Double, pull: SIMD2<Double>) -> [SIMD2<Float>] {
        let px = 0.32 * tanh(pull.x * 2.5), py = 0.32 * tanh(pull.y * 2.5), t = time * 0.6
        func p(_ x: Double, _ y: Double) -> SIMD2<Float> { SIMD2(Float(x), Float(y)) }
        func inner(_ v: Double) -> Double {
            let d = v - 0.5, a = abs(d), knee = 0.3, room = 0.12
            return a > knee ? 0.5 + (d < 0.0 ? -1.0 : 1.0) * (knee + room * tanh((a - knee) / room)) : v
        }
        return [
            p(0.0, 0.0), p(inner(0.5 + 0.22 * sin(t * 0.55) + px * 0.6), 0.0), p(1.0, 0.0),
            p(0.0, inner(0.5 + 0.2 * sin(t * 0.47 + 1.0) + py * 0.6)), p(inner(0.5 + 0.24 * sin(t * 0.41 + 0.6) + px), inner(0.5 + 0.22 * sin(t * 0.6 + 2.1) + py)), p(1.0, inner(0.5 + 0.2 * sin(t * 0.52 + 3.0) + py * 0.6)),
            p(0.0, 1.0), p(inner(0.5 + 0.22 * sin(t * 0.45 + 2.0) + px * 0.6), 1.0), p(1.0, 1.0),
        ]
    }
}

package func qrStudioEmojiIndex(r: Int, c: Int, count: Int) -> Int {
    guard count > 0 else { return 0 }
    let value = (c - (r - (r & 1)) / 2 - r) % count
    return value < 0 ? value + count : value
}

package func qrStudioPhaseGroup(hash: Double) -> Int {
    min(5, max(0, Int(hash * 6.0)))
}

package struct QrStudioStageStack<Item> {
    package private(set) var layers: [(id: Int, item: Item)] = []
    private var serial = 0

    package init() {}

    package mutating func push(_ item: Item) -> Int {
        self.serial += 1
        self.layers.append((self.serial, item))
        return self.serial
    }

    package mutating func revealCompleted(id: Int) -> [Item] {
        guard let index = self.layers.firstIndex(where: { $0.id == id }) else { return [] }
        let removed = self.layers.prefix(index).map(\.item)
        self.layers.removeFirst(index)
        return removed
    }
}

package enum QrStudioSweep {
    package static func hash(_ x: Int32, _ y: Int32) -> Double {
        var h = UInt32(bitPattern: x) &* 0x8DA6_B343 ^ UInt32(bitPattern: y) &* 0xD816_3841
        h ^= h >> 13; h = h &* 0x5BD1_E995; h ^= h >> 15
        return Double(h & 0xFFFF) / 65535.0
    }

    package static func noise(_ x: Double, _ y: Double) -> Double {
        let ix = floor(x), iy = floor(y), ux = QrStudioCurve.smooth(x - ix), uy = QrStudioCurve.smooth(y - iy)
        let i = Int32(ix), j = Int32(iy)
        let a = self.hash(i, j), b = self.hash(i &+ 1, j), c = self.hash(i, j &+ 1), d = self.hash(i &+ 1, j &+ 1)
        let ab = a + (b - a) * ux
        return ab + (c + (d - c) * ux - ab) * uy
    }
}
