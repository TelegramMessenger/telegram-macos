import Foundation

struct PortableMovieSound {
    static let longestDelay: Int64 = 300_000_000
    private static let gap = 0.05
    let rate: Int
    private(set) var length = 0

    init(rate: Int) { self.rate = rate }

    var seconds: Double { Double(length) / Double(rate) }
    var end: Int64 { Int64((seconds * 1_000_000_000).rounded()) }

    mutating func add(_ sound: [UInt8], until elapsed: Int64, limit: Int64, to writer: PlatformMovieWriter) -> Bool {
        let count = sound.count / 2, gap = samples(elapsed) - count - length, isFirst = length == 0
        let missed = isFirst ? min(max(0, -gap), count) : 0
        let silence = isFirst || Double(gap) > Self.gap * Double(rate) ? max(0, gap) : 0
        let room = max(0, samples(limit) - length)
        return write([UInt8](repeating: 0, count: min(silence, room) * 2) + sound.dropFirst(missed * 2).prefix(min(count, max(0, room - silence)) * 2), to: writer)
    }

    mutating func fill(until elapsed: Int64, to writer: PlatformMovieWriter) -> Bool {
        while true {
            let count = min(samples(elapsed) - length, rate), before = length
            guard count > 0 else { return true }
            guard write([UInt8](repeating: 0, count: count * 2), to: writer) else { return false }
            guard length > before else { return true }
        }
    }

    private mutating func write(_ sound: [UInt8], to writer: PlatformMovieWriter) -> Bool {
        guard !sound.isEmpty else { return true }
        let answer = writer.append(sound: sound)
        if answer == .written { length += sound.count / 2 }
        return answer != .failed
    }

    private func samples(_ nanoseconds: Int64) -> Int { Int((Double(nanoseconds) * Double(rate) / 1_000_000_000).rounded(.down)) }
}
