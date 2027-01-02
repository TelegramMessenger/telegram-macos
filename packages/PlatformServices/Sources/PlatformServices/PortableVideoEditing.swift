import Foundation

final class PortableVideoAsset {
    let plan: MediaPlan
    let track: MediaTrack
    let start: Double
    let decoder: PlatformMediaDecoding
    let pictures: PlatformPictures

    init?(_ url: URL, _ decoder: PlatformMediaDecoding, _ pictures: PlatformPictures) {
        guard let contents = decoder.contents(of: url), let film = MediaDraft().inserting(MediaDraft(contents, of: url), keepsTransform: true) else { return nil }
        let plan = MediaPlan(film)
        guard let track = plan.pictures.first, track.size.width > 0, track.size.height > 0 else { return nil }
        (self.plan, self.track, start, self.decoder, self.pictures) = (plan, track, film.inserted.span.lowerBound.seconds, decoder, pictures)
    }

    func open(_ composition: AnyObject, longestSkip: Double = MediaPictures.longestSkip, isCancelled: @escaping () -> Bool = { false }) -> MediaPictures? {
        guard let composition = composition as? PortableMediaComposition else { return nil }
        return MediaPictures(composition, decoder, pictures, longestSkip: longestSkip, isCancelled: isCancelled)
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

    public var duration: Double { asset.track.span.upperBound.seconds }
    public var naturalSize: CGSize { asset.track.size }
    public var transform: AffineTransform { asset.track.transform }
    public var nativeAsset: AnyObject { asset }

    public func composition(size: CGSize, transform: AffineTransform) -> AnyObject? {
        guard let width = Int(exactly: size.width.rounded()), let height = Int(exactly: size.height.rounded()), PlatformVideoFrame.bytes(width: width, height: height) > 0,
              [transform.m11, transform.m12, transform.m21, transform.m22, transform.tX, transform.tY].allSatisfy(\.isFinite), transform.inverted() != nil else { return nil }
        return PortableMediaComposition(asset.plan, rule: .placed(size: size, step: Self.step, transform: transform))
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
