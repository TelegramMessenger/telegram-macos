public enum TimerKind: Hashable {
    case highlightEnd(IntentId)
    case highlightFadeEnd(IntentId)
    case showProgress(IntentId)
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
