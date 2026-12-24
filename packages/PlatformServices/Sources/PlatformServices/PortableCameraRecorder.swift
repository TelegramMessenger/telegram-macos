import Foundation

public final class PortableCameraRecorder: PlatformCameraVideoRecorder {
    private final class Take {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        let limit: Int64
        let run: Int
        var sound: PortableMovieSound?
        var writer: PlatformMovieWriter?
        var format: PlatformMovieFormat?
        var startedAt: Int64?
        var lastFrame: Int64 = 0
        var frameLength = PortableCameraRecorder.usualFrame
        var isStopping = false

        init(limit: Int64, run: Int, soundRate: Int?) { (self.limit, self.run, sound) = (limit, run, soundRate.map(PortableMovieSound.init)) }

        deinit { discard() }

        var end: Int64 { isStopping ? min(PortableCameraRecorder.shortest, limit) : limit }

        func discard() {
            guard let writer else { return }
            self.writer = nil
            writer.cancel()
            remove()
        }

        func remove() { try? FileManager.default.removeItem(at: url) }
    }

    private static let second: Int64 = 1_000_000_000
    private static let shortest: Int64 = 200_000_000
    private static let usualFrame: Int64 = 33_333_333
    private static let longestFrame: Int64 = 100_000_000
    private static let longest = 86_400.0

    public var onStarted: (() -> Void)?
    public var onFinished: ((URL?, Double) -> Void)?
    private let queue: DispatchQueue
    private let makeWriter: (URL, PlatformMovieFormat) -> PlatformMovieWriter?
    private let after: (Double, @escaping () -> Void) -> Void
    private weak var feed: PortableCameraFeed?
    private var take: Take?

    public convenience init(queue: DispatchQueue, makeWriter: @escaping (URL, PlatformMovieFormat) -> PlatformMovieWriter?) {
        self.init(queue: queue, makeWriter: makeWriter) { queue.asyncAfter(deadline: .now() + $0, execute: DispatchWorkItem(block: $1)) }
    }

    init(queue: DispatchQueue, makeWriter: @escaping (URL, PlatformMovieFormat) -> PlatformMovieWriter?, after: @escaping (Double, @escaping () -> Void) -> Void) {
        (self.queue, self.makeWriter, self.after) = (queue, makeWriter, after)
    }

    public var hasVideoConnection: Bool { feed?.hasCamera == true }

    public func install(in session: AnyObject, allowsAudio: Bool) {
        guard let feed = session as? PortableCameraFeed else { return }
        self.feed = feed
        feed.connect(on: queue, hearsSound: allowsAudio) { [weak self] event in
            switch event {
            case let .frame(frame, time): self?.add(frame, at: time)
            case let .sound(bytes, time): self?.add(bytes, at: time)
            case .silent: break
            case let .ended(run): if self?.take?.run == run { self?.finish() }
            }
        }
    }

    public func record(maximumDuration: Double) {
        guard take == nil else { return }
        guard let feed, feed.isRunning, maximumDuration > 0 else {
            onFinished?(nil, 0)
            return
        }
        let take = Take(limit: Int64(min(maximumDuration, Self.longest) * Double(Self.second)), run: feed.run, soundRate: feed.soundRate)
        self.take = take
        after(5) { [weak self, weak take] in
            guard let self, let take, self.take === take, take.startedAt == nil else { return }
            self.fail()
        }
    }

    public func stop() {
        guard let take, !take.isStopping else { return }
        if take.startedAt != nil, take.lastFrame >= min(Self.shortest, take.limit) { return finish() }
        take.isStopping = true
        after(0.35) { [weak self, weak take] in
            guard let self, let take, self.take === take, take.startedAt != nil else { return }
            self.finish()
        }
    }

    public func cancel() {
        take?.discard()
        take = nil
    }

    private func add(_ frame: PlatformVideoFrame, at time: Int64) {
        guard let take else { return }
        guard let start = take.startedAt else { return begin(take, with: frame, at: time) }
        let elapsed = time - start
        guard elapsed < take.end else { return finish(at: take.end) }
        guard let writer = take.writer, take.format?.fits(frame) == true else { return finish() }
        guard elapsed > take.lastFrame, let stamp = Self.stamp(elapsed) else { return }
        switch writer.append(frame, at: stamp) {
        case .written:
            (take.frameLength, take.lastFrame) = (min(elapsed - take.lastFrame, Self.longestFrame), elapsed)
            if !fill(take, until: elapsed - PortableMovieSound.longestDelay) { fail() }
        case .skipped: break
        case .failed: fail()
        }
    }

    private func begin(_ take: Take, with frame: PlatformVideoFrame, at time: Int64) {
        let format = PlatformMovieFormat(frame, soundRate: take.sound?.rate)
        if take.writer == nil { (take.writer, take.format) = (makeWriter(take.url, format), format) }
        guard let writer = take.writer, take.format == format, let zero = Self.stamp(0) else { return fail() }
        switch writer.append(frame, at: zero) {
        case .written:
            take.startedAt = time
            onStarted?()
        case .skipped: break
        case .failed: fail()
        }
    }

    private func add(_ sound: [UInt8], at time: Int64) {
        guard let take, let start = take.startedAt, let writer = take.writer else { return }
        if take.sound?.add(sound, until: time - start, limit: take.end, to: writer) == false { fail() }
    }

    private func fill(_ take: Take, until time: Int64) -> Bool {
        guard let writer = take.writer else { return true }
        return take.sound?.fill(until: time, to: writer) != false
    }

    private func finish(at limit: Int64? = nil) {
        guard let take else { return }
        let last = min(limit ?? take.lastFrame + take.frameLength, take.limit)
        guard let writer = take.writer, take.startedAt != nil, let end = Self.stamp(last), fill(take, until: last) else { return fail() }
        self.take = nil
        writer.finish(at: end) { [weak self, queue] done in
            queue.async { [weak self] in
                take.writer = nil
                guard done, let onFinished = self?.onFinished else {
                    take.remove()
                    self?.onFinished?(nil, 0)
                    return
                }
                onFinished(take.url, end.seconds)
            }
        }
    }

    private func fail() {
        cancel()
        onFinished?(nil, 0)
    }

    private static func stamp(_ nanoseconds: Int64) -> PlatformVideoTime? { PlatformVideoTime(ticks: nanoseconds, timescale: Int32(second)) }
}
