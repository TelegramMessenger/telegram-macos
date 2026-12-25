#if !canImport(Darwin)
import Foundation

public struct CallVideoSource {
    public let frame: CallVideoFrame
    public let pixels: CallVideoFrame.Pixels

    public init(frame: CallVideoFrame, pixels: CallVideoFrame.Pixels) {
        self.frame = frame
        self.pixels = pixels
    }
}

public final class CallVideoPictureMaker<Picture> {
    public struct Shown {
        public let metrics: CallVideo.VideoMetrics
        public let pictures: [Int: Picture]
    }

    private let makePicture: (CallVideoBitmap) -> Picture?
    private var pending: CallVideoSource?
    private var current: CallVideoSource?
    private var made: Set<Int> = []

    public init(picture: @escaping (CallVideoBitmap) -> Picture?) {
        makePicture = picture
    }

    public func make(_ next: CallVideoSource?, for wanted: [Int: CGSize]) -> Shown? {
        pending = next ?? pending
        let isNew = pending != nil && (current == nil || !wanted.isEmpty)
        if isNew, let source = pending {
            pending = nil
            guard CallVideoPlanes(source.frame, source.pixels) != nil else { return nil }
            (current, made) = (source, [])
        }
        guard let current, isNew || !made.isSuperset(of: wanted.keys), let upright = CallVideoFrame(pixelLayout: current.frame.pixelLayout) else { return nil }
        made = Set(wanted.keys)
        var bySize: [CallVideoPictureSize: Picture] = [:]
        var result: [Int: Picture] = [:]
        for (id, size) in CallVideoPictureSizes.plan(for: current.frame.resolution, wanted: wanted) {
            if bySize[size] == nil { bySize[size] = upright.bitmap(current.pixels, size: size).flatMap(makePicture) }
            result[id] = bySize[size]
        }
        return Shown(metrics: current.frame.metrics, pictures: result)
    }
}
#endif
