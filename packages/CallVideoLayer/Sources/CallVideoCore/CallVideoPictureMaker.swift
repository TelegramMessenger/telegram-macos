import Foundation

public struct CallVideoSource {
    public let frame: CallVideoFrame
    public let pixels: CallVideoFrame.Pixels

    public init(frame: CallVideoFrame, pixels: CallVideoFrame.Pixels) {
        self.frame = frame
        self.pixels = pixels
    }

    public var isComplete: Bool { CallVideoPlanes(frame, pixels) != nil }

    public func upright(_ size: CallVideoPictureSize) -> CallVideoBitmap? {
        CallVideoFrame(pixelLayout: frame.pixelLayout)?.bitmap(pixels, size: size)
    }
}

public final class CallVideoPictureMaker<Frame, Source, Picture> {
    public struct Shown {
        public let metrics: CallVideo.VideoMetrics
        public let pictures: [Int: Picture]
        public let backdrop: Picture?

        public func merged(over older: Shown?) -> Shown {
            guard let older, older.metrics == metrics else { return self }
            return Shown(metrics: metrics, pictures: older.pictures.merging(pictures) { _, newer in newer }, backdrop: backdrop ?? older.backdrop)
        }
    }

    public static var backdropInterval: Double { 0.1 }

    private let source: (Frame) -> Source?
    private let frame: (Source) -> CallVideoFrame
    private let picture: (Source, CallVideoPictureSize) -> Picture?
    private let keep: (Set<CallVideoPictureSize>) -> Void
    private let backdrop: (Source) -> Picture?
    private let now: () -> Double
    private var pending: Frame?
    private var current: Source?
    private var made: Set<Int> = []
    private var backdropMade: (time: Double, metrics: CallVideo.VideoMetrics)?

    public init(source: @escaping (Frame) -> Source?, frame: @escaping (Source) -> CallVideoFrame, picture: @escaping (Source, CallVideoPictureSize) -> Picture?,
                keep: @escaping (Set<CallVideoPictureSize>) -> Void = { _ in }, backdrop: @escaping (Source) -> Picture? = { _ in nil },
                now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        (self.source, self.frame, self.picture, self.keep, self.backdrop, self.now) = (source, frame, picture, keep, backdrop, now)
    }

    public func make(_ next: Frame?, for wanted: [Int: CGSize], backdrop wantsBackdrop: Bool = false) -> Shown? {
        pending = next ?? pending
        let isNew = pending != nil && (current == nil || !wanted.isEmpty)
        if isNew, let next = pending {
            pending = nil
            guard let read = source(next) else { return nil }
            (current, made) = (read, [])
        }
        if isNew && !wantsBackdrop { backdropMade = nil }
        guard let current else { return nil }
        let frame = frame(current), metrics = frame.metrics
        let picturesDue = isNew || !made.isSuperset(of: wanted.keys)
        let time = now()
        let backdropDue = wantsBackdrop && (backdropMade == nil || (isNew && (backdropMade?.metrics != metrics || time - (backdropMade?.time ?? 0) >= Self.backdropInterval)))
        guard picturesDue || backdropDue else { return nil }
        var bySize: [CallVideoPictureSize: Picture] = [:]
        var result: [Int: Picture] = [:]
        if picturesDue {
            made = Set(wanted.keys)
            for (id, size) in CallVideoPictureSizes.plan(for: frame.resolution, wanted: wanted) {
                if bySize[size] == nil { bySize[size] = picture(current, size) }
                result[id] = bySize[size]
            }
            keep(Set(bySize.keys))
        }
        var behind: Picture?
        if backdropDue {
            behind = backdrop(current)
            backdropMade = (time, metrics)
        }
        return Shown(metrics: metrics, pictures: result, backdrop: behind)
    }
}
