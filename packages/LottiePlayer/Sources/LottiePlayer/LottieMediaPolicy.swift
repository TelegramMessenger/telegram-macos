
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
}
