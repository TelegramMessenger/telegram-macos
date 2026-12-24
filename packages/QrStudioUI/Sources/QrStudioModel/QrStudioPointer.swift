import Foundation
import LoomGeometry

package struct QrStudioTilt {
    package static let eventMask: UInt64 = 1 << 5 | 1 << 9
    private static let limit = 0.35

    package private(set) var value = SIMD2<Double>(0.0, 0.0)
    private var target = SIMD2<Double>(0.0, 0.0)

    package init() {}

    package mutating func point(at point: CGPoint?, in size: CGSize) {
        guard let point, point.x >= 0.0, point.y >= 0.0, point.x < size.width, point.y < size.height else {
            self.target = .zero
            return
        }
        func offset(_ value: CGFloat, _ length: CGFloat) -> Double {
            Double(max(-1.0, min(1.0, (value - length * 0.5) / max(1.0, length * 0.5)))) * Self.limit
        }
        self.target = SIMD2(offset(point.y, size.height), offset(point.x, size.width))
    }

    package mutating func step() { self.value += (self.target - self.value) * 0.08 }
}

package struct QrStudioDrag {
    private static let restingTime = 0.1

    private var last: (dx: Double, dy: Double, time: Double)?
    private var velocity = CGSize(width: 0.0, height: 0.0)

    package init() {}

    package mutating func move(dx: Double, dy: Double, ended: Bool, at time: Double, pan: QrStudioPan) {
        if let last = self.last {
            // The button is usually released a moment after the last movement, in the same place.
            let isReleased = ended && dx == last.dx && dy == last.dy && time - last.time < Self.restingTime
            if time > last.time, !isReleased {
                self.velocity = CGSize(width: (dx - last.dx) / (time - last.time), height: (dy - last.dy) / (time - last.time))
            }
        } else {
            self.velocity = CGSize(width: 0.0, height: 0.0)
            pan.begin(at: time)
        }
        let translation = CGSize(width: dx, height: dy)
        if ended {
            pan.end(translation: translation, velocity: self.velocity, at: time)
            self.last = nil
        } else {
            self.last = (dx, dy, time)
            pan.update(translation: translation)
        }
    }
}
