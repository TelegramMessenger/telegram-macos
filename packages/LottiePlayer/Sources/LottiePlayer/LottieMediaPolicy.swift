
public extension LottiePlayPolicy {
    static func media(loop: Bool, still: Bool, held: Int?, from: Int?, to: Int?) -> LottiePlayPolicy {
        if let held {
            let frame = Int32(clamping: held)
            return .loopAt(firstStart: frame, range: frame ... frame)
        }
        if still {
            return from.map { .toEnd(from: Int32(clamping: $0)) } ?? .framesCount(1)
        }
        if loop {
            return .loop
        }
        switch (from.map { Int32(clamping: $0) }, to.map { Int32(clamping: $0) }) {
        case let (start?, end?):
            return .loopAt(firstStart: min(start, end), range: min(start, end) ... max(start, end))
        case let (start?, nil):
            return .toEnd(from: start)
        case let (nil, end?):
            return .onceToFrame(end)
        case (nil, nil):
            return .onceEnd
        }
    }

    func frameMode(still: Bool = false) -> String {
        if still { return "still" }
        switch self {
        case .loop: return "loop"
        case let .loopAt(_, range): return "loop:from=\(range.lowerBound):to=\(range.upperBound)"
        case .once, .toStart: return "once:end=first"
        case .onceEnd: return "once:end=last"
        case let .toEnd(from): return "once:from=\(from):end=last"
        case let .onceToFrame(frame): return "once:to=\(frame):end=last"
        case let .framesCount(count): return count > 1 ? "once:to=\(count - 1):end=last" : "still"
        case let .playCount(count): return count > 0 ? "once:count=\(count):end=first" : "still"
        }
    }
}
