import Foundation

public final class PortableCameraRecorder: PlatformCameraVideoRecorder {
    private final class Take {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        let limit: Int64
        let run: Int
        let soundRate: Int?
        var movie: PortableMovieTake?
        var isStopping = false

        init(limit: Int64, run: Int, soundRate: Int?) { (self.limit, self.run, self.soundRate) = (limit, run, soundRate) }

        var end: Int64 { isStopping ? min(PortableCameraRecorder.shortest, limit) : limit }
    }

    private static let second: Int64 = 1_000_000_000
    private static let shortest: Int64 = 200_000_000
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

    deinit { cancel() }

    public var hasVideoConnection: Bool { feed?.hasCamera == true }

    public func install(in session: AnyObject, allowsAudio: Bool) {
        guard let feed = session as? PortableCameraFeed else { return }
        self.feed = feed
        feed.connect(on: queue, hearsSound: allowsAudio) { [weak self] event in
            guard let self, let take = self.take else { return }
            switch event {
            case let .frame(frame, time): self.add(frame, at: time, in: take)
            case let .sound(bytes, time):
                if take.movie?.append(sound: bytes, at: time, limit: take.end) == false { self.fail() }
            case .silent: break
            case let .ended(run): if take.run == run { self.finish() }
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
            guard let self, let take, self.take === take, take.movie?.startedAt == nil else { return }
            self.fail()
        }
    }

    public func stop() {
        guard let take, !take.isStopping else { return }
        if let movie = take.movie, movie.startedAt != nil, movie.lastFrame >= min(Self.shortest, take.limit) { return finish() }
        take.isStopping = true
        after(0.35) { [weak self, weak take] in
            guard let self, let take, self.take === take, take.movie?.startedAt != nil else { return }
            self.finish()
        }
    }

    public func cancel() {
        take?.movie?.discard()
        take = nil
    }

    private func add(_ frame: PlatformVideoFrame, at time: Int64, in take: Take) {
        if take.movie == nil {
            take.movie = PortableMovieTake(take.url, format: PlatformMovieFormat(frame, soundRate: take.soundRate), makeWriter: makeWriter)
        }
        guard let movie = take.movie else { return fail() }
        if let start = movie.startedAt, time - start >= take.end { return finish(at: take.end) }
        guard movie.format.fits(frame) else { return finish() }
        if !movie.append(at: time, onStarted: onStarted, frame: { frame }) { fail() }
    }

    private func finish(at limit: Int64? = nil) {
        guard let take else { return }
        guard let movie = take.movie, movie.startedAt != nil else { return fail() }
        self.take = nil
        movie.finish(at: min(limit ?? movie.videoEnd, take.limit), on: queue) { [weak self] seconds in
            guard let seconds else { self?.onFinished?(nil, 0); return }
            guard let onFinished = self?.onFinished else { return movie.remove() }
            onFinished(movie.url, seconds)
        }
    }

    private func fail() {
        cancel()
        onFinished?(nil, 0)
    }
}
