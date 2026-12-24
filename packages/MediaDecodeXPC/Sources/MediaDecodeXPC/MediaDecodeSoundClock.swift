struct MediaDecodeSoundClock {
    private static let resamplerDelay = 0.003
    private static let labelTolerance = 0.02
    private static let longestTrim = 0.2
    private let rate: Double
    private var end: Int?

    init(rate: Int) { self.rate = Double(rate) }

    var isRunning: Bool { end != nil }

    mutating func place(_ label: Int, count: Int, following: Int?) -> Int {
        let start = end.map { abs(label - $0) <= samples(Self.labelTolerance) ? $0 : label } ?? first(label, count, following)
        end = start + count
        return start
    }

    private func first(_ label: Int, _ count: Int, _ following: Int?) -> Int {
        let trimmed = following.map { $0 - label - count } ?? 0
        return (samples(Self.resamplerDelay) ... samples(Self.longestTrim)).contains(trimmed) ? label + trimmed : label
    }

    private func samples(_ seconds: Double) -> Int { Int(seconds * rate) }
}
