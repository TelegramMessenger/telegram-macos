import Foundation
import TGUIKit

struct ProfileMediaSubtitle: Equatable {
    let text: NSAttributedString
    let tabId: Int32?
    let tabIndex: Int?
}

struct ProfileSubtitleTransition {
    struct Frame: Equatable {
        let showsPane: Bool
        let opacity: CGFloat
        let offsetY: CGFloat
    }

    private static let duration = 0.24
    private var showsPane = false
    private var animation: (from: CGFloat, start: TimeInterval)?

    mutating func update(distanceToPin: CGFloat?, at time: TimeInterval, animated: Bool) {
        let target = distanceToPin.map { showsPane ? $0 < 4 : $0 <= 0 } ?? false
        if !animated || distanceToPin == nil {
            showsPane = target
            animation = nil
        } else if target != showsPane {
            let current = progress(at: time)
            showsPane = target
            animation = current == (target ? 1 : 0) ? nil : (current, time)
        } else if !isAnimating(at: time) {
            animation = nil
        }
    }

    func isAnimating(at time: TimeInterval) -> Bool {
        return animation.map { time - $0.start < Self.duration } ?? false
    }

    func frame(at time: TimeInterval, sameText: Bool) -> Frame {
        let progress = progress(at: time)
        if sameText {
            return Frame(showsPane: progress >= 0.5, opacity: 1, offsetY: 0)
        }
        let showsPane = progress > 0.5
        return Frame(showsPane: showsPane, opacity: abs(2 * progress - 1), offsetY: showsPane ? (1 - progress) * 5 : 0)
    }

    private func progress(at time: TimeInterval) -> CGFloat {
        let target: CGFloat = showsPane ? 1 : 0
        guard let animation, isAnimating(at: time) else { return target }
        let elapsed = max(0, time - animation.start) / Self.duration
        let eased = bezierPoint(0.42, 0, 0.58, 1, elapsed)
        return animation.from + (target - animation.from) * eased
    }
}
