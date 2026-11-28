import Foundation

public enum DictationStartRetraction: Equatable {
    case drop
    case fade
    case none
}

public struct DictationTonePolicy: Equatable {
    public static let chordGrace = 0.04
    public static let retractFade = 0.02
    public static let doneMinimumAfterStop = 2.0
    public static let idleRelease = 300.0

    public private(set) var stoppedAt: Double?
    public private(set) var quietAt: Double?
    public private(set) var startPending = false
    public private(set) var startUntil: Double?

    public init() {}

    public mutating func requestStart() {
        startPending = true
    }

    public mutating func admit(_ tone: DictationTone, at now: Double, duration: Double) -> Bool {
        switch tone {
        case .stop:
            stoppedAt = now
        case .done:
            if let stoppedAt, now - stoppedAt < Self.doneMinimumAfterStop {
                return false
            }
        case .start:
            startPending = false
            startUntil = now + duration
        case .cancel, .error:
            break
        }
        quietAt = max(quietAt ?? now, now + duration)
        return true
    }

    public mutating func retractStart(at now: Double) -> DictationStartRetraction {
        if startPending {
            startPending = false
            return .drop
        }
        if let startUntil, now < startUntil {
            self.startUntil = nil
            return .fade
        }
        startUntil = nil
        return .none
    }

    public func idle(at now: Double) -> Bool {
        guard let quietAt else { return true }
        return now >= quietAt + Self.idleRelease
    }
}
