import Foundation
import TelegramRust

public enum ChatCompactStreamReveal {
    public struct Reveal: Equatable {
        public let from: Int
        public let to: Int
        public let duration: Double
        public let restart: Int
    }

    public struct Window: Equatable {
        let from: Int
        let to: Int
        let start: TimeInterval
        let duration: Double

        func shown(at time: TimeInterval) -> Int {
            guard duration > 0, to > from else { return to }
            let fraction = min(1, max(0, (time - start) / duration))
            return from + Int(Double(to - from) * fraction)
        }

        public func reveal(at time: TimeInterval) -> Reveal? {
            let remaining = start + duration - time
            guard remaining > 0, to > from else { return nil }
            let restart = Int(truncatingIfNeeded: Int64(start * 1000) & 0x7fff_ffff)
            return Reveal(from: shown(at: time), to: to, duration: remaining, restart: restart)
        }
    }

    private struct Track {
        var text: String
        var window: Window?
        var order: Int
    }

    static let speed: Double = 80
    static let maxLag: Double = 0.25
    private static let capacity = 32
    private static let lock = NSLock()
    private static var tracks: [AnyHashable: Track] = [:]
    private static var order = 0

    public static func begin(_ key: AnyHashable, at now: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        guard tracks[key] == nil else { return }
        order += 1
        tracks[key] = Track(text: "", window: nil, order: order)
        trim(now: now, keeping: key)
    }

    public static func update(_ key: AnyHashable, text: String, at now: TimeInterval) -> Window? {
        lock.lock()
        defer { lock.unlock() }
        guard var track = tracks[key] else { return nil }
        if track.text != text {
            var input = Array(track.text.utf8), result = [Int64](repeating: 0, count: 2)
            let oldLength = input.count; input.append(contentsOf: text.utf8)
            guard telegram_compact_stream_prefix(UInt64(oldLength), input, input.count, &result, 16) == TELEGRAM_RUST_DONE else { return track.window }
            let prefix = Int(result[0]), length = Int(result[1])
            let shown = min(prefix, track.window?.shown(at: now) ?? 0)
            let gap = length - shown
            track.window = gap > 0 ? Window(from: shown, to: length, start: now, duration: min(Double(gap) / speed, maxLag)) : nil
            track.text = text
            order += 1
            track.order = order
            tracks[key] = track
        }
        return track.window
    }

    public static func blocks(_ window: Window, ranges: [NSRange], at time: TimeInterval) -> [Reveal?] {
        guard let whole = window.reveal(at: time) else { return ranges.map { _ in nil } }
        return ranges.map { range in
            let from = max(0, min(range.length, whole.from - range.location))
            let to = max(0, min(range.length, whole.to - range.location))
            guard to > from else { return nil }
            return Reveal(from: from, to: to, duration: whole.duration, restart: whole.restart)
        }
    }

    private static func trim(now: TimeInterval, keeping key: AnyHashable) {
        guard tracks.count > capacity else { return }
        let finished = tracks.filter { $0.key != key && ($0.value.window.map { now >= $0.start + $0.duration } ?? true) }
            .sorted { $0.value.order < $1.value.order }
        for (key, _) in finished.prefix(tracks.count - capacity) {
            tracks.removeValue(forKey: key)
        }
    }
}
