import Foundation

final class PortableVideoAsset {
    let track: MediaTimeline
    let start: Double
    let decoder: PlatformMediaDecoding
    let pictures: PlatformPictures

    init?(_ url: URL, _ decoder: PlatformMediaDecoding, _ pictures: PlatformPictures) {
        guard let source = PortableMediaComposition(url: url, decoder: decoder)?.pictures.first, source.span.duration > .zero,
              source.size.width > 0, source.size.height > 0 else { return nil }
        var track = MediaTimeline(id: 1)
        track.transform = source.transform
        track.insert(source.span, of: source, at: .zero)
        (self.track, start, self.decoder, self.pictures) = (track, source.span.start.seconds, decoder, pictures)
    }

    func open(_ composition: AnyObject, longestSkip: Double = MediaPictures.longestSkip, isCancelled: @escaping () -> Bool = { false }) -> MediaPictures? {
        guard let composition = composition as? PortableMediaComposition else { return nil }
        return MediaPictures(composition, decoder.exporting(to: CGSize(width: 0, height: 0), isCancelled: isCancelled), pictures, longestSkip: longestSkip, isCancelled: isCancelled)
    }
}

extension PortableMediaComposition {
    func fitted(within maximum: CGSize) -> PortableMediaComposition? {
        guard case let .placed(size, step, transform) = rule else { return nil }
        let limits = [(maximum.width, size.width), (maximum.height, size.height)].filter { $0.0 > 0 && $0.0.isFinite }
        guard let (limit, side) = limits.min(by: { $0.0 / $0.1 < $1.0 / $1.1 }) else { return nil }
        func even(_ edge: CGFloat) -> CGFloat { max(2, (edge * min(limit, side) / side / 2).rounded(.down) * 2) }
        let target = CGSize(width: even(size.width), height: even(size.height))
        var placed = transform
        placed.append(AffineTransform(scaleByX: target.width / size.width, byY: target.height / size.height))
        return with(.placed(size: target, step: step, transform: placed))
    }
}

public final class PortableVideoEditSession: PlatformVideoEditSession {
    private static let step: MediaFrameStep = (1, 30)
    private static let interval = 0.032
    private let asset: PortableVideoAsset
    private let player: PlatformMediaPlayer
    private var observers: [PlatformObservation] = []

    public init?(url: URL, decoder: PlatformMediaDecoding, pictures: PlatformPictures, player: PlatformMediaPlayer) {
        guard let asset = PortableVideoAsset(url, decoder, pictures) else { return nil }
        (self.asset, self.player) = (asset, player)
        player.setAspectFill(true)
        player.isMuted = true
        player.load(.url(url))
    }

    deinit { stop() }

    public var duration: Double { asset.track.end.seconds }
    public var naturalSize: CGSize { asset.track.size }
    public var transform: AffineTransform { asset.track.transform }
    public var nativeAsset: AnyObject { asset }

    public func composition(size: CGSize, transform: AffineTransform) -> AnyObject? {
        guard let width = Int(exactly: size.width.rounded()), let height = Int(exactly: size.height.rounded()), PlatformVideoFrame.bytes(width: width, height: height) > 0,
              [transform.m11, transform.m12, transform.m21, transform.m22, transform.tX, transform.tY].allSatisfy(\.isFinite), transform.inverted() != nil else { return nil }
        return PortableMediaComposition(pictures: [asset.track], rule: .placed(size: size, step: Self.step, transform: transform))
    }

    public func configurePlayback(composition: AnyObject) -> Bool {
        guard let composition = composition as? PortableMediaComposition else { return false }
        player.setVideoComposition(composition)
        return true
    }

    public func playbackLayer() -> AnyObject? { player.videoLayer }

    public func seek(time: PlatformVideoTime, end: PlatformVideoTime) {
        stop()
        player.setForwardEndTime(asset.start + end.seconds)
        player.seek(to: asset.start + time.seconds, tolerance: 0, completion: nil)
    }

    public func play(progress: @escaping (Double) -> Void, ended: @escaping () -> Void) {
        stop()
        let start = asset.start
        observers = [player.observePeriodicTime(interval: Self.interval) { progress($0 - start) }, player.observeDidPlayToEnd(ended)]
        player.play()
    }

    public func stop() {
        observers.forEach { $0.cancel() }
        observers = []
        player.pause()
    }

    public func thumbnail(composition: AnyObject, time: PlatformVideoTime, maximumSize: CGSize) -> PlatformImage? {
        asset.open(composition).flatMap { PortableMediaEditing.still($0, at: MediaTicks(time), maximumSize) }
    }
}

public final class PortableVideoFileExport: PlatformVideoFileExport {
    private final class Job {
        private let almost = 0.99
        private let lock = NSLock()
        private var started = false
        private var isStopped = false
        private var reached = 0.0
        private var length: Double?

        var isCancelled: Bool { lock.withLock { isStopped } }
        var progress: Double { lock.withLock { reached } }
        var duration: Double? { lock.withLock { length } }

        func start() -> Bool {
            lock.withLock {
                guard !started, !isStopped else { return false }
                started = true
                return true
            }
        }

        func reach(_ part: Double) { lock.withLock { reached = max(reached, min(almost, part)) } }

        func finish(_ seconds: Double, from file: PlatformMovieFile, to output: URL) -> Bool {
            lock.withLock {
                guard !isStopped, file.move(to: output) != nil else { return false }
                (length, reached) = (seconds, 1)
                return true
            }
        }

        func cancel() { lock.withLock { if length == nil { isStopped = true } } }
    }

    private static let longestEdge = 480.0
    private static let bitsPerPixel = 0.12
    private static let leastBitRate = 64_000.0
    private static let room = 0.9
    private static let attempts = 3
    private let asset: PortableVideoAsset
    private let composition: PortableMediaComposition
    private let range: MediaSpan
    private let output: URL
    private let maximumBytes: Int64
    private let openMovie: MediaMovieOpener
    private let job = Job()

    init?(_ request: PlatformVideoFileExportRequest, opener: @escaping MediaMovieOpener) {
        let largest = CGSize(width: Self.longestEdge, height: Self.longestEdge)
        guard let asset = request.asset as? PortableVideoAsset, let composition = (request.composition as? PortableMediaComposition)?.fitted(within: largest) else { return nil }
        range = MediaSpan(MediaTicks(request.startTime), MediaTicks(request.endTime)).clipped(to: MediaSpan(.zero, composition.length))
        guard range.duration > .zero else { return nil }
        (self.asset, self.composition, output, maximumBytes, openMovie) = (asset, composition, request.output, request.maximumBytes, opener)
    }

    deinit { job.cancel() }

    public var progress: Double { job.progress }
    public var duration: Double? { job.duration }

    public func start(completed: @escaping (Bool) -> Void) {
        guard job.start(), !PlatformFiles.exists(output) else { return completed(false) }
        let (asset, composition, range, output, maximumBytes, openMovie, job) = (asset, composition, range, output, maximumBytes, openMovie, job)
        DispatchQueue(label: "PlatformServices.video.export", qos: .userInitiated).async {
            completed(Self.write(asset, composition, range, to: output, maximumBytes, openMovie, job))
        }
    }

    public func cancel() { job.cancel() }

    private static func write(_ asset: PortableVideoAsset, _ composition: PortableMediaComposition, _ range: MediaSpan, to output: URL,
                              _ maximumBytes: Int64, _ openMovie: @escaping MediaMovieOpener, _ job: Job) -> Bool {
        guard case let .placed(size, step, _) = composition.rule else { return false }
        let wanted = Double(size.width * size.height) * Double(step.timescale) / Double(step.value) * bitsPerPixel
        var bitRate = max(leastBitRate, min(wanted, Double(maximumBytes) * 8 / range.duration.seconds * room))
        for _ in 0 ..< attempts {
            guard !job.isCancelled else { return false }
            let export = MediaMovieExport(for: output, open: openMovie) { job.isCancelled }
            defer { export.file?.discard() }
            export.progress = job.reach
            guard export.run(composition, asset.decoder, asset.pictures, range: range, settings: MediaMovieSettings(videoBitRate: Int(bitRate))),
                  let file = export.file else { return false }
            if file.size <= maximumBytes { return job.finish(range.duration.seconds, from: file, to: output) }
            bitRate *= Double(maximumBytes) / Double(file.size) * room
            guard bitRate >= 1000 else { return false }
        }
        return false
    }
}
