import Foundation

public enum TimerKind: Hashable {
    case highlightEnd(IntentId)
    case highlightFadeEnd(IntentId)
    case showProgress(IntentId)
    case lockTimeout(LockId)
    case expansionStreamIdle(LockId)
    case inputIdle(UInt64)
}

public struct TimerRequest: Hashable {
    public var kind: TimerKind
    public var at: PositionTime

    public init(kind: TimerKind, at: PositionTime) {
        self.kind = kind
        self.at = at
    }
}

public protocol PositionClock: AnyObject {
    var now: PositionTime { get }
    func schedule(_ request: TimerRequest, _ fire: @escaping (TimerRequest) -> Void)
    func cancel(_ kind: TimerKind)
}
