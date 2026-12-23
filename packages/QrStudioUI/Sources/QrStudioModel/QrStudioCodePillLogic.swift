import Foundation
import LoomGeometry

package enum QrStudioCodeAction: String, Hashable {
    case expire, permanent, restore, renew

    package func constrained(toTemporary temporary: Bool) -> QrStudioCodeAction {
        temporary && self == .permanent ? .expire : self
    }
}

package struct QrStudioCodeState: Equatable {
    package static let lifetime: Double = 60.0
    package static let refreshLead: Double = 20.0

    package var removeFee = false
    package var expires = false
    package var issuedAt: Double = -100.0
    package var pourFrom: Double = 0.0
    package var lifetime: Double = QrStudioCodeState.lifetime

    package init() {}

    package func remaining(at time: Double) -> Double {
        max(0.0, self.lifetime - (time - self.issuedAt))
    }

    package func needsNextCode(at time: Double) -> Bool {
        self.removeFee && self.expires && self.remaining(at: time) <= Self.refreshLead
    }

    package mutating func perform(_ action: QrStudioCodeAction, at time: Double) {
        let wasExpiring = self.expires
        switch action {
        case .expire: self.removeFee = true; self.expires = true
        case .permanent: self.removeFee = true; self.expires = false
        case .restore: self.removeFee = false; self.expires = false
        case .renew: break
        }
        self.pourFrom = wasExpiring && self.expires ? self.remaining(at: time) / self.lifetime : 0.0
        self.issuedAt = time
    }

    package mutating func adopt(deadline: Double, at time: Double) {
        if time - self.issuedAt < QrStudioBurn.refill {
            self.lifetime = max(1.0, deadline - self.issuedAt)
        } else {
            self.pourFrom = min(1.0, self.remaining(at: time) / self.lifetime)
            self.issuedAt = time
            self.lifetime = max(1.0, deadline - time)
        }
    }
}

package struct QrStudioShatter: Equatable {
    package static let duration: Double = 0.75

    package var at: Double
    package var width: CGFloat
    package var level: Double

    package init(at: Double, width: CGFloat, level: Double) { (self.at, self.width, self.level) = (at, width, level) }

    package var front: CGFloat { min(self.width, CGFloat(self.level) * (self.width + QrStudioBurn.band)) }
}

package struct QrStudioParticle {
    package var x: CGFloat
    package var y: CGFloat
    package var radius: CGFloat
    package var alpha: Double
    package var heat: Double
    package var halo: Bool
}

package enum QrStudioBurn {
    package static let band: CGFloat = 10.0
    package static let edge: CGFloat = 4.0
    package static let refill: Double = 0.36
    package static let dustRate: Double = 90.0
    package static let dustLongest: Double = 2.2

    package static func shatters(_ state: QrStudioCodeState, action: QrStudioCodeAction) -> Bool {
        state.expires && (action == .restore || action == .permanent)
    }

    package static func pour(_ state: QrStudioCodeState, at time: Double) -> Double {
        let x = QrStudioCurve.clamp01((time - state.issuedAt) / self.refill)
        return state.pourFrom + (1.0 - state.pourFrom) * (0.55 * x + 0.45 * x * x)
    }

    package static func level(_ state: QrStudioCodeState, at time: Double) -> Double {
        guard state.removeFee, state.expires else { return 0.0 }
        return min(state.remaining(at: time) / state.lifetime, self.pour(state, at: time))
    }

    package static func front(_ state: QrStudioCodeState, width: CGFloat, at time: Double) -> CGFloat {
        (width + self.band) * CGFloat(self.level(state, at: time))
    }

    package static func liquid(_ state: QrStudioCodeState, at time: Double) -> CGFloat {
        state.expires ? CGFloat(1.0 - QrStudioCurve.smooth(QrStudioCurve.clamp01((time - state.issuedAt - self.refill) / 0.15))) : 0.0
    }

    package static func isPouring(_ state: QrStudioCodeState, at time: Double) -> Bool {
        let since = time - state.issuedAt
        return state.expires && since >= -0.05 && since < self.refill + 0.5
    }

    package static func ragged(_ y: CGFloat, _ time: Double) -> CGFloat {
        CGFloat(0.55 * QrStudioSweep.noise(Double(y) / 2.6 + 11.0, time * 0.7) + 0.45 * QrStudioSweep.noise(Double(y) / 0.9 + 3.0, time * 1.6))
    }

    package static func meniscus(_ y: CGFloat, height: CGFloat, time: Double) -> CGFloat {
        let u = (y - height / 2.0) / (height / 2.0)
        return 7.0 * u * u + CGFloat(0.9 * sin(Double(y) * 0.7 + time * 16.0))
    }

    package static func flash(_ state: QrStudioCodeState, at time: Double) -> Double {
        guard state.expires else { return 0.0 }
        let s = time - state.issuedAt - self.refill
        guard s > -0.03, s < 0.3 else { return 0.0 }
        return s < 0.0 ? (s + 0.03) / 0.03 : exp(-s / 0.07)
    }

    private static func capsuleChord(_ y: CGFloat, height: CGFloat) -> CGFloat {
        let r = height / 2.0, dy = y - r
        return max(0.0, r * r - dy * dy).squareRoot()
    }

    package static func capsuleRight(_ y: CGFloat, pill: CGSize) -> CGFloat {
        pill.width - pill.height / 2.0 + self.capsuleChord(y, height: pill.height)
    }

    package static func capsuleLeft(_ y: CGFloat, height: CGFloat) -> CGFloat {
        height / 2.0 - self.capsuleChord(y, height: height)
    }

    package static func cutOutline(front: CGFloat, rect: CGRect, time: Double, liquid: CGFloat) -> [CGPoint] {
        if front >= rect.maxX + self.band {
            return [CGPoint(x: rect.minX - 2.0, y: rect.minY - 2.0), CGPoint(x: rect.maxX + 2.0, y: rect.minY - 2.0), CGPoint(x: rect.maxX + 2.0, y: rect.maxY + 2.0), CGPoint(x: rect.minX - 2.0, y: rect.maxY + 2.0)]
        }
        guard front > rect.minX else { return [] }
        let steps = 26
        let edge = (0 ... steps).map { i -> CGPoint in
            let y = rect.minY - 2.0 + (rect.height + 4.0) * CGFloat(i) / CGFloat(steps)
            return CGPoint(x: front - self.edge * self.ragged(y, time) * (1.0 - liquid) - self.meniscus(y - rect.minY, height: rect.height, time: time) * liquid, y: y)
        }
        return [CGPoint(x: rect.minX - 2.0, y: rect.minY - 2.0)] + edge + [CGPoint(x: rect.minX - 2.0, y: rect.maxY + 2.0)]
    }

    package static func timerParticles(_ state: QrStudioCodeState, pill: CGSize, at time: Double) -> [QrStudioParticle] {
        guard state.removeFee, state.expires, pill.width > 0.0 else { return [] }
        var result: [QrStudioParticle] = []
        self.pourParticles(state, pill: pill, at: time, into: &result)
        let start = state.issuedAt + self.refill
        guard time > start else { return result }

        let now = self.front(state, width: pill.width, at: time)
        if now > 1.0 {
            for j in 0 ..< 8 {
                let y = 2.0 + (pill.height - 4.0) * CGFloat(j) / 7.0
                let x = now - self.edge * self.ragged(y, time)
                guard x < self.capsuleRight(y, pill: pill) - 0.5 else { continue }
                let flicker = QrStudioSweep.noise(Double(j) * 3.1, time * 3.2)
                result.append(QrStudioParticle(x: x, y: y, radius: 1.8 + 1.2 * CGFloat(flicker), alpha: 0.15 * (0.5 + 0.5 * flicker), heat: 1.0, halo: true))
            }
        }

        let first = max(0, Int(floor((time - self.dustLongest - start) * self.dustRate)))
        let last = Int(floor((time - start) * self.dustRate))
        guard last >= first else { return result }
        for k in first ... last {
            let born = start + Double(k) / self.dustRate
            func h(_ salt: Int32) -> Double { QrStudioSweep.hash(Int32(truncatingIfNeeded: k), salt) }
            let spark = h(9) > 0.92
            let life = spark ? 0.6 + 0.5 * h(3) : 1.1 + 1.1 * h(3)
            let tau = time - born
            guard tau >= 0.0, tau < life else { continue }
            let bornFront = self.front(state, width: pill.width, at: born)
            guard bornFront > 1.0 else { continue }
            let y = 1.5 + (pill.height - 3.0) * CGFloat(h(1))
            let edgeX = Double(min(bornFront - self.edge * self.ragged(y, born), self.capsuleRight(y, pill: pill))) - 0.8 + 1.4 * h(2)
            guard edgeX > 0.0 else { continue }
            let k01 = tau / life, speed = spark ? 2.2 : 1.0
            let px = edgeX + (8.0 + 24.0 * h(4)) * speed * tau + 7.0 * tau * tau + 2.2 * sin(2.6 * tau + 6.283 * h(6)) * tau
            let py = Double(y) - (4.0 + 14.0 * h(5)) * speed * tau - 6.0 * tau * tau + 1.8 * cos(3.3 * tau + 6.283 * h(7)) * tau
            let radius = (spark ? 0.6 : 0.45 + 1.3 * pow(h(8), 2.2)) * (1.0 - 0.5 * k01)
            let heat = max(0.0, 1.0 - k01 * (spark ? 1.4 : 2.5))
            let alpha = min(1.0, tau * 12.0) * pow(1.0 - k01, 1.4) * 0.95
            if heat > 0.05 {
                result.append(QrStudioParticle(x: CGFloat(px), y: CGFloat(py), radius: CGFloat(radius * 3.0 * (0.6 + 0.4 * heat)), alpha: 0.22 * alpha * heat, heat: heat, halo: true))
            }
            result.append(QrStudioParticle(x: CGFloat(px), y: CGFloat(py), radius: CGFloat(radius), alpha: alpha, heat: heat, halo: false))
        }
        return result
    }

    private static func pourParticles(_ state: QrStudioCodeState, pill: CGSize, at time: Double, into result: inout [QrStudioParticle]) {
        let since = time - state.issuedAt
        guard since >= 0.0, since < self.refill + 0.5 else { return }
        func spark(_ x: Double, _ y: Double, _ r: Double, _ alpha: Double) {
            result.append(QrStudioParticle(x: CGFloat(x), y: CGFloat(y), radius: CGFloat(r * 3.2), alpha: 0.3 * alpha, heat: 1.0, halo: true))
            result.append(QrStudioParticle(x: CGFloat(x), y: CGFloat(y), radius: CGFloat(r), alpha: alpha, heat: 1.0, halo: false))
        }
        for k in 0 ..< 18 {
            let born = self.refill * Double(k) / 18.0
            func h(_ salt: Int32) -> Double { QrStudioSweep.hash(Int32(truncatingIfNeeded: k &+ 9000), salt) }
            let life = 0.22 + 0.2 * h(3), tau = since - born
            guard tau >= 0.0, tau < life else { continue }
            let y = 2.0 + (pill.height - 4.0) * CGFloat(h(1))
            let bornFront = self.front(state, width: pill.width, at: state.issuedAt + born)
            let x0 = min(bornFront - self.meniscus(y, height: pill.height, time: state.issuedAt + born), self.capsuleRight(y, pill: pill))
            let k01 = tau / life
            spark(Double(x0) + (-14.0 + 32.0 * h(4)) * tau, Double(y) - (20.0 + 40.0 * h(5)) * tau + 18.0 * tau * tau, (0.5 + 0.9 * h(8)) * (1.0 - 0.5 * k01), pow(1.0 - k01, 1.2))
        }
        let s = since - self.refill
        guard s >= 0.0 else { return }
        for k in 0 ..< 26 {
            func h(_ salt: Int32) -> Double { QrStudioSweep.hash(Int32(truncatingIfNeeded: k &+ 7000), salt) }
            let life = 0.25 + 0.25 * h(3)
            guard s < life else { continue }
            let k01 = s / life, angle = (h(1) - 0.5) * 2.5
            let distance = (110.0 + 170.0 * h(4)) * (1.0 - exp(-6.0 * s)) / 6.0
            let y0 = pill.height * (0.12 + 0.76 * CGFloat(h(2)))
            let x0 = Double(self.capsuleRight(y0, pill: pill)) - 2.0
            spark(x0 + cos(angle) * distance, Double(y0) + sin(angle) * distance - 10.0 * s, (0.7 + 1.4 * h(8)) * (1.0 - 0.6 * k01), pow(1.0 - k01, 1.3))
        }
    }

    package static func shatterParticles(_ shatter: QrStudioShatter, at time: Double) -> [QrStudioParticle] {
        let since = time - shatter.at, front = shatter.front
        guard since >= 0.0, since < QrStudioShatter.duration, front > 1.0 else { return [] }
        let height: CGFloat = 24.0, pill = CGSize(width: shatter.width, height: height)
        let count = Int(70.0 + 230.0 * front / max(shatter.width, 1.0))
        let cx = Double(front) / 2.0, cy = Double(height) / 2.0, heat = max(0.0, 1.0 - since / 0.2)
        var result: [QrStudioParticle] = []
        result.reserveCapacity(count * 2)
        for k in 0 ..< count {
            func r(_ salt: Int32) -> Double { QrStudioSweep.hash(Int32(truncatingIfNeeded: k &+ 5000), salt) }
            let y0 = 1.0 + (Double(height) - 2.0) * r(2)
            let left = Double(self.capsuleLeft(CGFloat(y0), height: height))
            let right = min(Double(front), Double(self.capsuleRight(CGFloat(y0), pill: pill)))
            guard right > left else { continue }
            let x0 = left + (right - left) * r(1)
            let dx0 = (x0 - cx) / max(cx, 1.0), dy0 = (y0 - cy) / cy * 1.6
            let a = atan2(dy0, dx0) + (r(3) - 0.5) * 1.6
            let len = (dx0 * dx0 + dy0 * dy0).squareRoot()
            let fine = r(8) < 0.82
            let life = fine ? 0.35 + 0.3 * r(5) : 0.5 + 0.25 * r(5)
            guard since < life else { continue }
            let speed = (fine ? 150.0 + 300.0 * r(4) : 80.0 + 120.0 * r(4)) * (0.55 + 0.45 * min(1.0, len))
            let drag = fine ? 6.0 : 4.5
            let travel = speed * (1.0 - exp(-drag * since)) / drag
            let k01 = since / life
            let px = x0 + cos(a) * travel + 2.4 * sin(5.0 * since + 6.283 * r(6)) * since
            let py = y0 + sin(a) * travel - (10.0 + 16.0 * r(7)) * since * since
            let size = (fine ? 0.45 + 0.9 * pow(r(9), 1.6) : 1.4 + 1.6 * r(9)) * (1.0 - 0.45 * k01)
            let alpha = pow(1.0 - k01, 1.25)
            if heat > 0.05 {
                result.append(QrStudioParticle(x: CGFloat(px), y: CGFloat(py), radius: CGFloat(size * 3.0), alpha: 0.28 * heat, heat: heat, halo: true))
            }
            result.append(QrStudioParticle(x: CGFloat(px), y: CGFloat(py), radius: CGFloat(size), alpha: alpha, heat: heat, halo: false))
        }
        return result
    }
}
