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
    }

    private let source: (Frame) -> Source?
    private let frame: (Source) -> CallVideoFrame
    private let picture: (Source, CallVideoPictureSize) -> Picture?
    private let keep: (Set<CallVideoPictureSize>) -> Void
    private var pending: Frame?
    private var current: Source?
    private var made: Set<Int> = []

    public init(source: @escaping (Frame) -> Source?, frame: @escaping (Source) -> CallVideoFrame, picture: @escaping (Source, CallVideoPictureSize) -> Picture?,
                keep: @escaping (Set<CallVideoPictureSize>) -> Void = { _ in }) {
        (self.source, self.frame, self.picture, self.keep) = (source, frame, picture, keep)
    }

    public func make(_ next: Frame?, for wanted: [Int: CGSize]) -> Shown? {
        pending = next ?? pending
        let isNew = pending != nil && (current == nil || !wanted.isEmpty)
        if isNew, let next = pending {
            pending = nil
            guard let read = source(next) else { return nil }
            (current, made) = (read, [])
        }
        guard let current, isNew || !made.isSuperset(of: wanted.keys) else { return nil }
        made = Set(wanted.keys)
        let frame = frame(current)
        var bySize: [CallVideoPictureSize: Picture] = [:]
        var result: [Int: Picture] = [:]
        for (id, size) in CallVideoPictureSizes.plan(for: frame.resolution, wanted: wanted) {
            if bySize[size] == nil { bySize[size] = picture(current, size) }
            result[id] = bySize[size]
        }
        keep(Set(bySize.keys))
        return Shown(metrics: frame.metrics, pictures: result)
    }
}
