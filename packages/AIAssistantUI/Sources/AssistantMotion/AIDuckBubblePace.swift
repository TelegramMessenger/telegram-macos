import Foundation

package enum AIDuckBubblePace: Equatable {
    case full
    case calm
    case paused

    static let calmRate: Double = 40
    package static let settle: TimeInterval = 0.3

    package static func select(calm: Bool, active: Bool) -> AIDuckBubblePace {
        guard calm else {
            return .full
        }
        return active ? .calm : .paused
    }

    package static func displayRate(_ maximumFramesPerSecond: Int?) -> Int {
        return min(120, max(60, maximumFramesPerSecond ?? 60))
    }

    static func divisor(displayRate: Int) -> Int {
        return max(1, Int((Double(max(1, displayRate)) / calmRate).rounded(.up)))
    }

    package static func interval(_ pace: AIDuckBubblePace, displayRate: Int) -> Double? {
        let frame = 1 / Double(max(1, displayRate))
        switch pace {
        case .full:
            return frame
        case .calm:
            return frame * Double(divisor(displayRate: displayRate))
        case .paused:
            return nil
        }
    }
}

package struct AIDuckBubblePacer {
    package private(set) var pace: AIDuckBubblePace = .full
    private(set) var calmSince: TimeInterval?

    package init() {}

    package mutating func wake() -> Bool {
        calmSince = nil
        guard pace != .full else {
            return false
        }
        pace = .full
        return true
    }

    package mutating func update(calm: Bool, active: Bool, now: TimeInterval) -> AIDuckBubblePace? {
        let wanted: AIDuckBubblePace
        if calm {
            let since = calmSince ?? now
            calmSince = since
            wanted = pace == .full && now - since < AIDuckBubblePace.settle ? .full : AIDuckBubblePace.select(calm: true, active: active)
        } else {
            calmSince = nil
            wanted = .full
        }
        guard wanted != pace else {
            return nil
        }
        pace = wanted
        return wanted
    }
}
