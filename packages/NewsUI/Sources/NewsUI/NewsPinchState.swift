import Cocoa

struct NewsPinchState {
    private var armed = true
    private var direction: CGFloat = 0

    mutating func update(ratio: CGFloat) -> NewsDisplayMode? {
        guard ratio.isFinite, ratio > 0 else { return nil }
        let progress = log(ratio) / -log(CGFloat(0.8))
        if abs(progress) <= 0.5 || progress * direction < 0 { armed = true }
        guard armed, abs(progress) >= 1 else { return nil }
        armed = false
        direction = progress > 0 ? 1 : -1
        return progress > 0 ? .expanded : .compact
    }


    static func feedbackScale(ratio: CGFloat) -> CGFloat {
        guard ratio.isFinite, ratio > 0 else { return 1 }
        let progress = log(ratio) / -log(CGFloat(0.8))
        return 1 + 0.04 * tanh(progress)
    }
}
