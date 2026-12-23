package struct DissolvePacing {
    package enum Event { case mainFree, presented }
    private var start: Double?
    private var mainFree = false
    private var inFlight = 0
    package private(set) var presented = false
    package private(set) var finished = false
    package var canSubmit: Bool { !finished && inFlight < 2 }

    package init() {}

    package mutating func signal(_ event: Event, now: Double) -> Bool {
        guard !finished, start == nil, now.isFinite else { return false }
        switch event {
        case .mainFree: mainFree = true
        case .presented: presented = true
        }
        guard mainFree && presented else { return false }
        start = now + 0.035
        return true
    }

    package mutating func submit(now: Double, duration: Double) -> Float? {
        guard canSubmit, now.isFinite, duration.isFinite, duration > 0 else { return nil }
        let elapsed = start.map { max(0, now - $0) } ?? 0
        guard elapsed <= duration else { return nil }
        inFlight += 1
        return Float(elapsed)
    }

    package mutating func finish() -> Bool {
        guard !finished else { return false }
        finished = true
        return true
    }

    package mutating func complete() { inFlight = max(0, inFlight - 1) }
}
