import Foundation

final class PortableMovieTake {
    private static let longestFrame: Int64 = 100_000_000
    let url: URL
    let format: PlatformMovieFormat
    private let writer: PlatformMovieWriter
    private var sound: PortableMovieSound?
    private(set) var startedAt: Int64?
    private(set) var lastFrame: Int64 = 0
    private var frameLength: Int64 = 33_333_333

    init?(_ url: URL, format: PlatformMovieFormat, makeWriter: (URL, PlatformMovieFormat) -> PlatformMovieWriter?) {
        guard let writer = makeWriter(url, format) else { return nil }
        (self.url, self.format, self.writer) = (url, format, writer)
        sound = format.soundRate.map(PortableMovieSound.init)
    }

    var videoEnd: Int64 { lastFrame + frameLength }
    var end: Int64 { max(videoEnd, sound?.end ?? 0) }
    var soundSeconds: Double { sound?.seconds ?? 0 }

    func append(at time: Int64, onStarted: (() -> Void)? = nil, frame: () -> PlatformVideoFrame?) -> Bool {
        let elapsed = time - (startedAt ?? time)
        guard startedAt == nil || elapsed > lastFrame, let stamp = Self.stamp(elapsed), let frame = frame() else { return true }
        switch writer.append(frame, at: stamp) {
        case .skipped: return true
        case .failed: return false
        case .written:
            if startedAt == nil {
                startedAt = time
                onStarted?()
                return true
            }
            frameLength = min(elapsed - lastFrame, Self.longestFrame)
            lastFrame = elapsed
            return sound?.fill(until: elapsed - PortableMovieSound.longestDelay, to: writer) != false
        }
    }

    func append(sound bytes: [UInt8], at time: Int64, limit: Int64) -> Bool {
        guard let startedAt else { return true }
        return sound?.add(bytes, until: time - startedAt, limit: limit, to: writer) != false
    }

    func finish(at time: Int64, on queue: DispatchQueue, completed: @escaping (Double?) -> Void) {
        guard let end = Self.stamp(time), sound?.fill(until: time, to: writer) != false else {
            discard()
            return completed(nil)
        }
        writer.finish(at: end) { done in
            queue.async {
                if !done { self.remove() }
                completed(done ? end.seconds : nil)
            }
        }
    }

    func discard() {
        writer.cancel()
        remove()
    }

    func remove() { try? FileManager.default.removeItem(at: url) }

    private static func stamp(_ nanoseconds: Int64) -> PlatformVideoTime? { PlatformVideoTime(ticks: nanoseconds, timescale: 1_000_000_000) }
}
