import Foundation
import LoomGeometry

package enum DiamondDragPhase {
    case began, changed, ended, cancelled
}

package struct DiamondDrag {
    package struct Sample {
        package let translation: CGPoint
        package let velocity: CGPoint
        package let tapDirection: Float?
    }

    private let start: CGPoint
    private let startTime: Double
    private var previous: CGPoint
    private var samples: [(x: CGFloat, time: Double)]

    package init(position: CGPoint, time: Double) {
        start = position
        previous = position
        startTime = time
        samples = [(position.x, time)]
    }

    package mutating func move(to position: CGPoint, time: Double, ending: Bool, center: CGFloat?) -> Sample {
        let translation = CGPoint(x: position.x - previous.x, y: position.y - previous.y)
        previous = position
        samples.append((position.x, time))
        while samples.count > 2 && (samples[0].time < time - 0.08 || samples.count > 64) {
            samples.removeFirst()
        }
        let interval = CGFloat(max(time - samples[0].time, 1.0 / 240))
        let velocity = CGPoint(x: (position.x - samples[0].x) / interval, y: 0)
        let tap = ending && time >= startTime && time - startTime < 0.25 &&
            hypot(position.x - start.x, position.y - start.y) < 10
        return Sample(translation: translation, velocity: velocity, tapDirection: tap ? center.map { position.x < $0 ? -1 : 1 } : nil)
    }
}

package struct DiamondTranslation {
    private var previous: CGPoint?

    package init() {}

    package mutating func delta(_ total: CGPoint, began: Bool, ended: Bool) -> CGPoint? {
        if began { previous = .zero }
        guard let last = previous else { return nil }
        previous = ended ? nil : total
        return CGPoint(x: total.x - last.x, y: total.y - last.y)
    }

    package mutating func cancel() -> Bool {
        let active = previous != nil
        previous = nil
        return active
    }
}
