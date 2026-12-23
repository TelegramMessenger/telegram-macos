import AVFoundation
import Foundation

public protocol ThumbnailAsset {
    associatedtype VideoComposition
    func thumbnails(composition: VideoComposition?) -> AssetThumbnails
}

extension AVAsset: ThumbnailAsset {
    public func thumbnails(composition: AVVideoComposition?) -> AssetThumbnails {
        AssetThumbnails(asset: self, composition: composition)
    }
}

public struct AssetThumbnails {
    let asset: AVAsset
    let composition: AVVideoComposition?

    public var duration: (value: Int64, timescale: Int32)? {
        let duration = asset.duration
        return duration.isNumeric ? (duration.value, duration.timescale) : nil
    }

    public func thumbnailTime(at seconds: Double) -> (value: Int64, timescale: Int32)? {
        let duration = asset.duration
        guard duration.isNumeric, seconds < duration.seconds else { return nil }
        let time = CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
        guard time.isNumeric, time >= .zero, time < duration else { return nil }
        return (time.value, time.timescale)
    }

    public func generate(size: CGSize, ticks: [Int64], timescale: Int32, reply: @escaping (Int64, Int32, Int64, CGImage?) -> Void) -> () -> Void {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = size
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.videoComposition = composition
        let times = ticks.map { NSValue(time: CMTime(value: $0, timescale: timescale)) }
        generator.generateCGImagesAsynchronously(forTimes: times) { time, image, _, result, _ in
            if time.isNumeric { reply(time.value, time.timescale, time.epoch, result == .succeeded ? image : nil) }
        }
        return { generator.cancelAllCGImageGeneration() }
    }
}
