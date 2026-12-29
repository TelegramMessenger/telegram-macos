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

package enum QrStudioBurn {
    package static let band: CGFloat = 10.0
    package static let refill: Double = 0.36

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

    package static func flash(_ state: QrStudioCodeState, at time: Double) -> Double {
        guard state.expires else { return 0.0 }
        let s = time - state.issuedAt - self.refill
        guard s > -0.03, s < 0.3 else { return 0.0 }
        return s < 0.0 ? (s + 0.03) / 0.03 : exp(-s / 0.07)
    }

}
